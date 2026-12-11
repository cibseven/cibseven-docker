ARG VERSION=3.1.0
ARG JAVA=21
ARG OPENTELEMETRY_AGENT_VERSION=2.28.1

FROM alpine:3.25 as builder

# Re-declare to use in this stage (inherits the value from global)
ARG VERSION
ARG DISTRO=tomcat
ARG SNAPSHOT=true

ARG USER
ARG PASSWORD

ARG MAVEN_PROXY_HOST
ARG MAVEN_PROXY_PORT
ARG MAVEN_PROXY_USER
ARG MAVEN_PROXY_PASSWORD

ARG POSTGRESQL_VERSION
ARG MYSQL_VERSION


# --- OpenTelemetry Java Agent version argument ---
# Re-declare to use in this stage (inherits the value from global)
ARG OPENTELEMETRY_AGENT_VERSION

RUN apk add --no-cache \
        bash \
        ca-certificates \
        maven \
        tar \
        wget \
        xmlstarlet

COPY settings.xml download.sh cibseven-run.sh cibseven-tomcat.sh cibseven-wildfly.sh  /tmp/

RUN /tmp/download.sh
COPY wait_for_it-lib.sh /camunda/


##### FINAL IMAGE #####

# Named so that pipeline.sh can exclude this stage from the GitHub Actions layer cache
# (--no-cache-filter final): "apk upgrade" below must run on every CI build.
FROM alpine:3.25 AS final

# Re-declare to use in this stage (inherits the value from global)
ARG VERSION
ARG JAVA
ARG OPENTELEMETRY_AGENT_VERSION
ENV OPENTELEMETRY_AGENT_VERSION=${OPENTELEMETRY_AGENT_VERSION}

ENV DB_DRIVER=
ENV DB_URL=
ENV DB_USERNAME=
ENV DB_PASSWORD=
ENV DB_CONN_MAXACTIVE=20
ENV DB_CONN_MINIDLE=5
ENV DB_CONN_MAXIDLE=20
ENV DB_VALIDATE_ON_BORROW=false
ENV DB_VALIDATION_QUERY="SELECT 1"
ENV SKIP_DB_CONFIG=
ENV WAIT_FOR=
ENV WAIT_FOR_TIMEOUT=30
ENV TZ=UTC
ENV DEBUG=false
# AI Agent connector toggle. The ai-agent connector ships active-by-default in
# the Tomcat distribution. Set AI_AGENT_ENABLED=false to deactivate it at startup.
ENV AI_AGENT_ENABLED=true
# MCP toggle (run distribution only). The REST API MCP plugin shares the userlib-ai
# folder with the AI Agent connector, so it is the same switch: both are on when
# AI_AGENT_ENABLED or MCP_ENABLED is true. Set AI_AGENT_ENABLED=false (and leave
# MCP_ENABLED unset or false) to keep both off the classpath.
ENV MCP_ENABLED=
# Webclient schema toggle, overriding whatever the distribution configures. Unset means
# the distribution decides, which is to create the modeler, chat and notification tables.
# Set WEBCLIENT_EXTENSIONS_ENABLED=false to leave them out of the database.
ENV WEBCLIENT_EXTENSIONS_ENABLED=
ENV JAVA_OPTS=""
ENV WILDFLY_MANAGEMENT_BLOCKING_TIMEOUT=600

# OpenTelemetry Java agent toggle (opt-in). When false (the default) the agent is
# NOT attached on Tomcat/WildFly, mirroring the pre-2.x JMX_PROMETHEUS=false default.
# Set OTEL_AGENT_ENABLED=true to load the agent and configure exporters via OTEL_* below.
# (The Spring Boot run distribution always loads the agent via JAVA_OPTS.)
ENV OTEL_AGENT_ENABLED=false

# OpenTelemetry default exporter settings (all exporters disabled, user must configure)
# Note: The OTEL agent is loaded via server-specific variables (PREPEND_JAVA_OPTS for WildFly,
# CATALINA_OPTS for Tomcat) to avoid affecting CLI tools like jboss-cli.sh
ENV OTEL_SERVICE_NAME=cibseven \
    OTEL_JMX_CONFIG=/camunda/javaagent/jmx_config.yaml,/camunda/javaagent/jmx_custom_config.yaml \
    OTEL_JAVAAGENT_LOGGING=application \
    OTEL_LOG_LEVEL=error \
    OTEL_METRICS_EXPORTER=none \
    OTEL_LOGS_EXPORTER=none \
    OTEL_TRACES_EXPORTER=none \
    OTEL_EXPORTER_PROMETHEUS_HOST=0.0.0.0 \
    OTEL_EXPORTER_PROMETHEUS_PORT=9464

EXPOSE 8080 8000 9464

# "apk upgrade" first: "apk add" leaves packages that the base image already contains
# (busybox, libcrypto3, libssl3, zlib, ...) at the base image's version, so fixes
# published in the Alpine repository after the base image was built would be missed.
# No exact version pins: Alpine drops superseded package versions from its repository,
# so a pin such as zlib=1.4-r0 breaks the build once 1.4-r1 is released.
# Downgrading wait-for-it is necessary until this PR is merged
# https://github.com/vishnubob/wait-for-it/pull/68
RUN apk upgrade --no-cache \
    && apk add --no-cache \
        bash \
        ca-certificates \
        curl \
        openjdk${JAVA}-jre-headless \
        tzdata \
        tini \
        xmlstarlet \
    && curl -o /usr/local/bin/wait-for-it.sh \
      "https://raw.githubusercontent.com/vishnubob/wait-for-it/a454892f3c2ebbc22bd15e446415b8fcb7c1cfa4/wait-for-it.sh" \
    && chmod +x /usr/local/bin/wait-for-it.sh

RUN addgroup -g 1000 -S camunda && \
    adduser -u 1000 -S camunda -G camunda -h /camunda -s /bin/bash -D camunda
WORKDIR /camunda

RUN chgrp -R 0 /camunda && \
    chmod -R g=u /camunda

USER camunda

ENTRYPOINT ["/sbin/tini", "--"]
CMD ["./cibseven.sh"]

COPY --chown=camunda:camunda --from=builder /camunda .

# --- Add JMX config files (ensure these are present in your build context) ---
COPY --chown=camunda:camunda opentelemetry/jmx_config.yaml /camunda/javaagent/jmx_config.yaml
COPY --chown=camunda:camunda opentelemetry/jmx_custom_config.yaml /camunda/javaagent/jmx_custom_config.yaml

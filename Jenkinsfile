#!groovy

@Library('cib-pipeline-library@5.0.0') _

import de.cib.pipeline.library.Constants
import de.cib.pipeline.library.kubernetes.BuildPodCreator
import de.cib.pipeline.library.MavenArtifact

def opentelemetryAgentVersion = ""
def cibsevenVersion = ""

pipeline {
  agent {
    kubernetes {
      yaml BuildPodCreator.fromScratch(this)
          .withMavenJdk17Container()
          .withSyftContainer()
          .withBuildkitContainer([
                        resources: [
                            cpu: '4',
                            memory: '16Gi',
                            ephemeralStorage: '14Gi'
                        ]
                    ]
          )
          .asYaml()
      defaultContainer Constants.MAVEN_JDK_17_CONTAINER
    }
  }

  options {
    disableConcurrentBuilds()
  }

  // Parameter that can be changed in the Jenkins UI
  parameters {
    choice(
      name: 'DISTRO',
      choices: ['ALL', 'tomcat', 'wildfly', 'run'],
      description: 'Distribution to build and deploy (ALL builds and deploys every distribution, one by one)'
    )
    choice(
      name: 'JAVA_VERSION',
      choices: ['ALL', '21', '25'],
      description: 'Java version to build and deploy (ALL builds and deploys every Java version, one by one)'
    )
    booleanParam(
      name: 'DEPLOY_HARBOR_CIB_DE',
      defaultValue: false,
      description: 'Deploy to https://harbor.cib.de (snapshots, amd64 only)'
    )
    booleanParam(
      name: 'DEPLOY_DOCKER_HUB',
      defaultValue: false,
      description: 'Deploy to https://hub.docker.com (public released versions, amd64 only). Please, use GitHub Actions, to deploy all possible platforms. Patch versions will not be deployed into hub.docker.com.'
    )
  }

  stages {
    stage('prepare workspace and checkout') {
      steps {
        script {
          cibsevenVersion = sh(
            script: 'grep VERSION= Dockerfile | head -n1 | cut -d = -f 2',
            returnStdout: true
          ).trim()
          def snapshot = sh(
            script: 'grep SNAPSHOT= Dockerfile | head -n1 | cut -d = -f 2',
            returnStdout: true
          ).trim()
          if (snapshot == 'true') {
            cibsevenVersion += '-SNAPSHOT'
          }
          echo "CIB seven version ${cibsevenVersion}"
        }
      }
    }

    stage('harbor.cib.de') {
      when {
        expression { params.DEPLOY_HARBOR_CIB_DE == true }
      }
      steps {
        script {
          // oci-1-1 confirmed working against harbor.cib.de
          getDistrosToBuild().each { distro ->
            getJavaVersionsToBuild().each { javaVersion ->
              pushImage("harbor.cib.de/dev", "linux/amd64", cibsevenVersion, distro, javaVersion, "oci-1-1")
            }
          }
        }
      }
    }

    stage('hub.docker.com') {
      when {
        allOf {
          expression { params.DEPLOY_DOCKER_HUB == true }
          expression { !cibsevenVersion.endsWith('-SNAPSHOT') }
        }
      }
      steps {
        script {
          // Docker Hub's OCI 1.1 referrers support is unconfirmed; skip SBOM deployment
          // there until a mode is verified and explicitly set.
          getDistrosToBuild().each { distro ->
            getJavaVersionsToBuild().each { javaVersion ->
              pushImage("docker.io/cibseven", "linux/amd64", cibsevenVersion, distro, javaVersion, "none")
            }
          }
        }
      }
    }

  }
}

// Returns the list of distros to build: all of them if DISTRO == 'ALL', otherwise just the selected one.
def getDistrosToBuild() {
  return params.DISTRO == 'ALL' ? ['tomcat', 'wildfly', 'run'] : [params.DISTRO]
}

// Returns the list of Java versions to build: all of them if JAVA_VERSION == 'ALL', otherwise just the selected one.
def getJavaVersionsToBuild() {
  return params.JAVA_VERSION == 'ALL' ? ['21', '25'] : [params.JAVA_VERSION]
}

def pushImage(String destination, String platform, String cibsevenVersion, String distro, String javaVersion, String sbomDeployMode) {
  // Java 21 is the default and keeps the unprefixed tags; other Java versions get a javaNN- prefix.
  def javaPrefix = javaVersion == '21' ? "" : "java${javaVersion}-"
  def prefix = javaPrefix
  if (platform == "linux/arm64") {
    prefix = prefix + "arm64-"
  }
  if (distro && distro != '') {
    prefix = prefix + "${distro}-"
  }

  def isDefault = distro == 'tomcat'
  def isSnapshot = cibsevenVersion.endsWith('-SNAPSHOT')
  def deployLatest = !isSnapshot
  def imageTag = "${prefix}${cibsevenVersion}"
  def sbomFile = "cibseven-${imageTag}.cdx.json"
  def primaryImageRef = "${destination}/cibseven:${imageTag}"
  sbomDeployMode = (sbomDeployMode == "oci-1-1") ? sbomDeployMode : "none"

  // Additional tags of the same image
  def extraDestinations = []
  if (deployLatest) {
    extraDestinations.add("${destination}/cibseven:${prefix}latest")
    if (isDefault) {
      extraDestinations.add("${destination}/cibseven:${javaPrefix}${cibsevenVersion}")
      extraDestinations.add("${destination}/cibseven:${javaPrefix}latest")
    }
  }

  buildContainerImage(
    imageName: primaryImageRef,
    extraDestinations: extraDestinations,
    credentials: getRegistryCredentials(),
    args: [
      DISTRO: distro,
      // Base version without the -SNAPSHOT suffix
      VERSION: cibsevenVersion.replace('-SNAPSHOT', ''),
      SNAPSHOT: isSnapshot,
      JAVA: javaVersion
    ],
    builderArgs: [platform: platform],
    metadata: [licenses: ['Apache-2.0']]
  )

  if (sbomDeployMode != "none") {
    publishSbomToRegistry(primaryImageRef, sbomFile)
  }
}

// Credentials for Docker Hub. The library always adds those for harbor.cib.de.
def getRegistryCredentials() {
  return [[
    host: Constants.CIBSEVEN_DOCKERHUB_CONTAINER_REGISTRY_HOST,
    credentialsId: Constants.CIBSEVEN_DOCKERHUB_CONTAINER_REGISTRY_CREDENTIALS_ID
  ]]
}

// Scans the already-pushed image straight from the registry (no second build needed)
// and attaches the SBOM to the image via the OCI 1.1 referrers API (confirmed working on Harbor).
def publishSbomToRegistry(String imageRef, String sbomFile) {
  def cosignBinary = downloadCosign()

  container(Constants.SYFT_CONTAINER) {
    withContainerRegistryCredentials(getRegistryCredentials()) {
      sh """
        /syft ${imageRef} \
            --scope all-layers \
            --output cyclonedx-json=${sbomFile}
        test -s ${sbomFile}
        grep -Eq '"bomFormat"[[:space:]]*:[[:space:]]*"CycloneDX"' ${sbomFile}

        COSIGN_EXPERIMENTAL=1 ${cosignBinary} attach sbom \
            --sbom ${sbomFile} \
            --type cyclonedx \
            --registry-referrers-mode oci-1-1 \
            "${imageRef}"
      """
    }
  }
}

// cosign/curl are not available on this Jenkins agent, so fetch the cosign binary
// once via Maven's wagon plugin instead (mvn is guaranteed in the Maven container).
def downloadCosign() {
  def cosignVersion = "v2.4.1"
  // SHA256 of cosign-linux-amd64 for cosignVersion, from cosign's published checksums
  // file - update this alongside cosignVersion if it's ever bumped.
  def cosignSha256 = "8b24b946dd5809c6bd93de08033bcf6bc0ed7d336b7785787c080f574b89249b"
  def cosignBinary = "${env.WORKSPACE}/target/tools/cosign-linux-amd64"
  if (!fileExists(cosignBinary)) {
    container(Constants.MAVEN_JDK_17_CONTAINER) {
      withMaven(options: []) {
        sh """
          mvn -q org.codehaus.mojo:wagon-maven-plugin:3.0.0:download-single \
              -Dwagon.url=https://github.com/sigstore/cosign/releases/download/${cosignVersion} \
              -Dwagon.fromFile=cosign-linux-amd64 \
              -Dwagon.toDir=target/tools
          echo '${cosignSha256}  ${cosignBinary}' | sha256sum -c -
          chmod +x ${cosignBinary}
        """
      }
    }
  }
  return cosignBinary
}

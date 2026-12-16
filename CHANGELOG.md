# Changelog

## 29.6-1258-3 (2026-12-17)

- Register arm64 emulation (QEMU, `binfmt_misc`) on start with `$BINFMT_IMAGE`
  (default `tonistiigi/binfmt:qemu-v10.2.3`), so multi-arch (`linux/amd64,linux/arm64`) buildx builds
  work without each Jenkinsfile installing it; a failure only logs a warning

## 29.6-1258-2 (2026-12-10)

- Maven `settings.xml`: add the `github` server for GitHub Packages (`eea/maven-repo`), authenticated with
  `${env.JENKINS_USER}` / `${env.JENKINS_PASS}` (read by maven at runtime, the token is not written to disk);
  without it maven got `401 Unauthorized` once the local `~/.m2` cache was gone
- Always write `/root/.m2/settings.xml`; when DockerHub credentials are unset only the `docker.io` server is dropped

## 29.6-1258-1 (2026-12-09)

- Add transparent proxy sidecar (`/transparent-proxy.sh`): TCP 80/443 from the dind docker networks
  (docker build RUN steps, docker run containers, buildx builders) goes through the proxy, also for
  tools that ignore HTTP(S)_PROXY (corepack, yarn 2+, node fetch)

## 29.6-1258 (2026-12-07)

- Upgrade to swarm-client 1258.vda_14ddda_0613
- Use the HTTP_PROXY / HTTPS_PROXY / NO_PROXY environment everywhere: docker client
  `config.json` proxies (docker build RUN steps, docker run containers), maven `settings.xml`
  `<proxies>`, `JAVA_TOOL_OPTIONS`, `YARN_HTTP(S)_PROXY` and the `multiarch-builder` buildx builder
- Write the maven proxy settings in the homes used at runtime (`/var/jenkins_home/worker`, `/var/jenkins_home`)
- Wait for the docker daemon before `docker login`, pass the password with `--password-stdin`
- Fix the `multiarch-builder` existence check, the builder was never created
- Fix `USER ROOT` (invalid user) in Dockerfile

## 29.6.1-1254-1 (2026-08-04)

- Install and use tini to start


## 29.6.1-1254 (2026-06-29)

- Upgrade to docker 5:29.6.1

## 29.6-1254 (2026-06-25)

- Upgrade to swarm-client 1254.vf26a_5e188f26
- Upgrade to docker 5:29.6.0
- Upgrade to docker-compose v2.40.3
- Add docker buildx plugin and configure multiarch-builder

## 28.1-3.51-2 (2026-01-13)

- Upgrade to java 21, OS noble

## 28.1-3.51-1 (2026-01-09)

- Fix error messages, add sonar as maven plugin

## 28.1-3.51 (2025-10-30)

- Upgrade to swarm-client 3.51
- Upgrade to docker-compose v2.40.2

## 28.1-3.49 (2025-05-28)

- Upgrade to swarm-client 3.49
- Upgrade to docker 5:28.1.1
- Upgrade to docker-compose v2.36.1

## 27.5-3.49 (2025-01-20)

- Upgrade to swarm-client 3.49
- Upgrade to docker 5:27.5.0
- Upgrade to docker-compose v2.32.4

## 27.3-3.48 (2024-11-29)

- Upgrade to docker 5:27.3.1
- Upgrade to docker-compose v2.31.0

## 27.1-3.48 (2024-11-04)

- Upgrade to swarm-client 3.48

## 27.1-3.47 (2024-08-16)

- Upgrade to docker 27.1.2
- Upgrade to docker-compose 2.29.1

## 20.10-3.47 (2024-08-15)

- Upgrade to swarm-client 3.47
- Upgrade to Eclipse-temurin:17-jre-focal

## 20.10-3.46 (2024-06-18)

- Upgrade to swarm-client 3.46

## 20.10-3.44 (2024-01-31)

- Upgrade to swarm-client 3.44

## 20.10-3.42 (2023-12-14)

- Upgrade to swarm-client 3.42

## 20.10-3.41 (2023-10-25)

- Upgrade to swarm-client 3.41

## 20.10-3.40 (2023-04-11)

- Upgrade to swarm-client 3.40
- Upgrade to docker 5:20.10.24

## 20.10-3.39-1 (2023-03-20)

- Patch upgrade helm, kubectl
- Add buildx and configure as default docker build 

## 20.10-3.39 (2023-02-13)

- Upgrade to swarm-client 3.39
- Upgrade to docker 5:20.10.23~3-0~debian-bullseye

## 20.10-3.37 (2022-11-14)

- Upgrade to swarm-client 3.37
- Upgrade to docker `5:20.10.21~3-0~debian-bullseye`

## 20.10-3.30 (2022-03-01)

- Upgrade to swarm-client 3.30

## 20.10-3.29 (2021-12-21)

- Upgrade to jdk 11
- Upgrade to swarm-client 3.29
- Upgrade to docker `5:20.10.12~3-0~debian-bullseye`

## 19.03-3.27 (2021-06-30)

- Upgrade to swarm-client 3.27

## 19.03-3.26-1 (2021-06-08)

- Add Kubectl 1.21.1
- Add Helm 3.6.0

## 19.03-3.26 (2021-05-20)

- Upgrade to swarm-client 3.26
- Upgrade to docker-compose 1.29.2

## 19.03-3.25 (2021-03-17)

- Upgrade to swarm-client 3.25
- Upgrade to docker 5:19.03.15
- Upgrade to docker-compose 1.28.5

## 19.03-3.23 (2020-10-16)

- Upgrade docker to 19.03.13
- Upgrade docker-compose to 1.27.4
- Upgrade to swarm-client 3.23
- Upgrade to gosu 1.12

## 17.12-3.22 (2020-07-06)

- Upgrade to swarm-client 3.22
- Add ENV variable `RUN_AS_ROOT`

## 17.12-3.21 (2020-06-05)

- Upgrade to swarm-client 3.21
- Add ENV variable `OPENSSL_CONF`


## 17.12-3.18.1 (2020-03-20)

- Add rancher client v0.6.14


## 17.12-3.18 (2020-03-13)

- Upgrade to swarm-client 3.18

- Upgrade Docker Compose 1.25.4


## 17.12-3.17 (2019-12-02)

- Updated Swarm Client version 3.17

- Upgrade Docker Compose 1.25.0

- Fix bug in script to scan latest rancher catalog entry


## 17.12-3.16 (2019-05-29)

- Updated Swarm Client version 3.16

## 17.12-3.15.1 (2019-05-29)

- Install Python virtualenv

## 17.12-3.15 (2019-04-16)

- Updated Swarm Client version 3.15

- Upgrade Docker Compose 1.24.0


## 17.12-3.14 (2018-11-01)

- Fix docker.sock permissions by installing setfacl

- Upgrade to Docker 17.12 and Docker Compose 1.23.0

## 17.06-3.14 (2018-09-07)

- Updated Swarm Client version 3.14


## 17.06-3.13 (2018-04-06)

- Updated script to scan latest rancher catalog entry

## 17.06.2-3.12 (2018-04-06)

- Swarm Client version 3.12
- Docker 17.06.2-ce
- Added script to scan latest rancher catalog entry

## 1.13-3.9 (2018-03-20)

- Swarm Client version 3.9
- Docker-Compose 1.20.0
- Added Clair-scanner v8 (https://github.com/arminc/clair-scanner)

## 3.6.2 (2017-11-08)

- Add `-v /var/run/docker.sock:/var/run/docker.sock` support

- Docker-Compose 1.17.0

## 3.6.1 (2017-10-30)

- Removed @ from jenkins name

## (2017-10-23)

- Swarm Client version 3.6

## (2017-08-09)

- Docker 1.13.1
- Docker-Compose 1.9.0

## (2017-07-29)

- Swarm Client version 3.4

## (2016-05-25)

- Docker version 1.10.3

## 1.10 (2016-03-16)

- Docker version 1.10.2
- Docker Compose version 1.6.2

## 1.9 (2016-03-16)

- Docker version 1.9.1
- Docker Compose version 1.6.2

## 1.8 (2016-03-16)

- Docker version 1.8.2
- Docker Compose version 1.6.2

## 1.7 (2016-03-16)

- Docker version 1.7.1
- Docker Compose version 1.6.2

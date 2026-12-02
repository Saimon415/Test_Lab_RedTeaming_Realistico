# Multi-stage: build con gcc, runtime slim. notesd gira come servizio; cfgparse
# è disponibile per la sfida locale dopo un foothold su ws-dev.
FROM gcc:13 AS build
WORKDIR /src
COPY Makefile .
COPY src ./src
RUN make

FROM debian:12-slim
RUN useradd -m dev && mkdir -p /flags
COPY --from=build /src/notesd /usr/local/bin/notesd
COPY --from=build /src/cfgparse /usr/local/bin/cfgparse
COPY examples /home/dev/examples
EXPOSE 9100
# Le flag sono montate in /flags a runtime (bind-mount ro dal ruolo Ansible).
CMD ["/usr/local/bin/notesd", "9100"]

# Bastion DMZ: SSH raggiungibile SOLO dopo una Single Packet Authorization
# valida (fwknop). Costruito dall'host (che ha egress); le reti del lab no.
FROM debian:12-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
        openssh-server fwknop-server iptables ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/run/sshd

# Hardening sshd di base: no root, solo chiave pubblica.
RUN sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config \
    && sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config

# Utente di management non-root (target SSH dietro SPA).
RUN useradd -m -s /bin/bash ranger \
    && mkdir -p /home/ranger/.ssh \
    && chmod 700 /home/ranger/.ssh \
    && chown -R ranger:ranger /home/ranger/.ssh

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 22/tcp
EXPOSE 62201/udp
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

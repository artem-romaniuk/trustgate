ARG POSTGRES_IMAGE=postgres:17-alpine
FROM ${POSTGRES_IMAGE}

RUN apk add --no-cache restic openssh-client tzdata

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY trustgate-backup.sh /usr/local/bin/trustgate-backup
RUN chmod 755 /usr/local/bin/entrypoint.sh /usr/local/bin/trustgate-backup

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["crond"]

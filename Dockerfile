FROM python:3.13-alpine3.23 AS tools
RUN apk add --no-cache curl-dev libsodium-dev sqlite-dev libical-dev tzdata expat-dev musl-dev pkgconf && pip install --no-cache-dir ziglang==0.15.2
WORKDIR /src
FROM node:24-alpine AS web
WORKDIR /src/web
COPY web/package*.json ./
RUN npm ci --no-audit --no-fund
COPY web/ ./
RUN npm run build

FROM tools AS build
COPY build.zig ./
COPY src/ src/
COPY --from=web /src/src/dist/ src/dist/
# Target the architecture baseline, not the builder's CPU (e.g. Rosetta).
RUN python -m ziglang build test -Dcpu=baseline && python -m ziglang build -Dcpu=baseline -Doptimize=ReleaseSafe
COPY test_http.py test_household.py ./
COPY migration/import.py migration/test_compatible.py migration/
RUN python test_http.py && python test_household.py && python migration/test_compatible.py

FROM alpine:3.23
RUN apk add --no-cache libcurl ca-certificates libsodium sqlite-libs libical tzdata libexpat && mkdir /data && chown 65532:65532 /data
COPY --from=build /src/zig-out/bin/qualendar /usr/local/bin/qualendar
USER 65532:65532
ENV QUALENDAR_DB=/data/qualendar.db QUALENDAR_BIND=0.0.0.0
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/qualendar"]

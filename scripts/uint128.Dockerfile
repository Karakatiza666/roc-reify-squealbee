# PostgreSQL 15 with the extension pg-uint128 (PGXN uint128 1.0.1), for
# scripts/uint128_local.sh: docker build -t sqlb-uint128:pg15 -f scripts/uint128.Dockerfile scripts
FROM postgres:15-alpine
RUN apk add --no-cache --virtual .build build-base curl unzip \
 && mkdir /src && cd /src \
 && curl -fsSL -o uint128.zip https://api.pgxn.org/dist/uint128/1.0.1/uint128-1.0.1.zip \
 && unzip -q uint128.zip && cd uint128-1.0.1 \
 && make with_llvm=no && make install with_llvm=no \
 && cd / && rm -rf /src && apk del .build

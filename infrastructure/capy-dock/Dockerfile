# The sandbox image of the Capy dock on sea1: Capy's own image plus what agents
# here need often. A change needs a new digest in prepull.yaml; see
# docs/capy-docks.md.

# Capy's image with its digest, from .github/workflows/capy-dock-release.yaml.
ARG CAPY_IMAGE
# The version that binventory uses. It knows which libraries its WebKit needs.
ARG PLAYWRIGHT_VERSION=1.66.1

FROM ${CAPY_IMAGE} AS sandbox
ARG PLAYWRIGHT_VERSION
# Ubuntu 24.04 has PostgreSQL 16, so 18 comes from the PostgreSQL project.
# Tests start their own servers, so the image has no cluster.
RUN apt-get update \
  && apt-get install -y --no-install-recommends postgresql-common \
  && echo 'create_main_cluster = false' >> /etc/postgresql-common/createcluster.conf \
  && /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y \
  && apt-get install -y --no-install-recommends \
    binutils \
    build-essential \
    jq \
    pkg-config \
    postgresql-18 \
    ripgrep \
  && npx --yes "playwright-core@${PLAYWRIGHT_VERSION}" install-deps webkit \
  && rm -rf /var/lib/apt/lists/* /root/.npm

# Built before the image is pushed, and not part of it.
FROM sandbox AS test
ARG PLAYWRIGHT_VERSION
USER user
RUN set -eux; \
  cd "$(mktemp -d)"; \
  rg --version; jq --version; readelf --version; pkg-config --version; \
  google-chrome --version; \
  node --check /opt/capy/capy-dock-agent.mjs; \
  echo 'int main(void) { return 0; }' > main.c; cc main.c -o main; ./main; \
  export PATH="$PATH:/usr/lib/postgresql/18/bin"; \
  initdb --pgdata data --auth trust; \
  pg_ctl --pgdata data --wait --options "-c listen_addresses= -c unix_socket_directories=$PWD" start; \
  psql --host "$PWD" --dbname postgres --command 'SELECT version()'; \
  pg_ctl --pgdata data --wait stop; \
  npm install --no-fund --no-audit "playwright-core@${PLAYWRIGHT_VERSION}"; \
  npx playwright-core install webkit; \
  node -e "require('playwright-core').webkit.launch().then(async (b) => { console.log('WebKit', b.version()); await b.close(); })"

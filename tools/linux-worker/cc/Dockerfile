# The Linux worker image with a C toolchain and make, for the test of cantor-cc-rules (tools/test/linux_ci.sh).
# Its id is another base environment than that of the image it is built from.
FROM cantor-linux-worker:current
RUN apt-get update \
 && apt-get install -y --no-install-recommends gcc g++ libc6-dev make \
 && rm -rf /var/lib/apt/lists/*

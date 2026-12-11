# dd-deps image: dd-builder plus a finished aliBuild installation (sw/) of the DD dependencies,
# O2DPG and QualityControl. The installation is built beforehand by `dd-deps build` with sw/ on
# /data (resumable); this only copies it in. Build with `dd-deps image`, not by hand.
FROM dd-builder:slc10
ARG ALIDIST_COMMIT
ARG FLAVOUR
ARG BUILD_UID
ARG BUILD_GID
LABEL alidist.commit=$ALIDIST_COMMIT dd-deps.flavour=$FLAVOUR
COPY o2build ddbuild dd-entrypoint recc /usr/local/bin/
COPY alice-dd.sh /etc/profile.d/alice-dd.sh
# small root-owned step: git config, then hand /opt/alice (only home/ so far) to the build user
RUN git config --system --add safe.directory "*" && chown -R $BUILD_UID:$BUILD_GID /opt/alice
USER $BUILD_UID:$BUILD_GID
WORKDIR /opt/alice
# alidist: the checkout the installation was built from (--build-context alidist=...)
COPY --from=alidist --chown=$BUILD_UID:$BUILD_GID . alidist
# the installation, including o2build.env with the GPU flavour (--build-context sw=...)
COPY --from=sw --chown=$BUILD_UID:$BUILD_GID . sw
ENTRYPOINT ["/usr/local/bin/dd-entrypoint"]
CMD ["bash"]

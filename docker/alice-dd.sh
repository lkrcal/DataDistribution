# Environment for DataDistribution development and FST, from the aliBuild installation in /opt/alice/sw.
# Sourced by login shells (/etc/profile.d) and by the image entrypoint (dd-entrypoint).
export WORK_DIR=/opt/alice/sw
export ALIBUILD_WORK_DIR=$WORK_DIR
# DD requires (alidist datadistribution.sh), build tools, and the packages the FST needs
for _pkg in GCC-Toolchain boost fmt FairLogger libInfoLogger FairMQ Ppconsul protobuf grpc Monitoring ucx O2 \
            CMake ninja O2DPG QualityControl; do
  [ -f "$WORK_DIR/slc10_x86-64/$_pkg/latest/etc/profile.d/init.sh" ] && . "$WORK_DIR/slc10_x86-64/$_pkg/latest/etc/profile.d/init.sh"
done
unset _pkg
# git from the OS with LD_LIBRARY_PATH unset (alidist curl 7.70 breaks git-remote-https)
export PATH=$WORK_DIR/wrapper-scripts:$PATH

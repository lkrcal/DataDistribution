FROM registry.cern.ch/alisw/slc10-builder@sha256:1776dda62a0f64681f1f4d9d6dd2e6a5ec3c1858de1222f00228a3e85003ad36
ENV HOME=/opt/alice/home
# perl-*: needed by some alidist recipes (David); tmux, numactl: FST; clang-tools-extra: clangd for VS Code
RUN dnf install -y perl-IPC-Cmd perl-Time-Piece tmux numactl clang-tools-extra && dnf clean all \
 && pip3 install alibuild==2.0.8 \
 && mkdir -p $HOME/.config/alibuild && touch $HOME/.config/alibuild/disable-analytics \
 && chmod -R a+rwX /opt/alice

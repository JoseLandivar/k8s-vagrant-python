#!/bin/bash
set -euo pipefail

K8S_VERSION="v1.32"

echo ">>> [common] Deshabilitando swap (k8s lo exige)"
swapoff -a
sed -i '/ swap / s/^\(.*\)$/#\1/g' /etc/fstab

echo ">>> [common] Cargando modulos de kernel necesarios"
cat <<EOF >/etc/modules-load.d/k8s.conf
overlay
br_netfilter
EOF
modprobe overlay
modprobe br_netfilter

echo ">>> [common] Configurando sysctl (IP forwarding y bridge)"
cat <<EOF >/etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system >/dev/null

echo ">>> [common] Instalando paquetes base (iptables, containerd, etc.)"
apt-get update -qq
apt-get install -y -qq apt-transport-https ca-certificates curl gpg \
                       iptables containerd

echo ">>> [common] Forzando iptables-legacy (Debian 12 default es nft)"
update-alternatives --set iptables  /usr/sbin/iptables-legacy  || true
update-alternatives --set ip6tables /usr/sbin/ip6tables-legacy || true

echo ">>> [common] Configurando containerd con SystemdCgroup=true"
mkdir -p /etc/containerd
containerd config default | tee /etc/containerd/config.toml >/dev/null
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl restart containerd
systemctl enable containerd

echo ">>> [common] Agregando repositorio de Kubernetes ${K8S_VERSION}"
mkdir -p /etc/apt/keyrings
curl -fsSL "https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/Release.key" \
  | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/ /" \
  > /etc/apt/sources.list.d/kubernetes.list

echo ">>> [common] Instalando kubelet, kubeadm, kubectl"
apt-get update -qq
apt-get install -y -qq kubelet kubeadm kubectl
apt-mark hold kubelet kubeadm kubectl

echo ">>> [common] Configurando kubelet para usar IP de eth1: ${NODE_IP}"
echo "KUBELET_EXTRA_ARGS=--node-ip=${NODE_IP}" > /etc/default/kubelet
systemctl daemon-reload
systemctl enable kubelet

echo ">>> [common] Pre-pull de imagenes de control plane"
kubeadm config images pull --kubernetes-version="${K8S_VERSION}.0" >/dev/null 2>&1 || true

echo ">>> [common] DONE"

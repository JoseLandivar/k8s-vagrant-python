#!/bin/bash
set -euo pipefail

POD_CIDR="10.244.0.0/16"

echo ">>> [master] Inicializando control plane con kubeadm en ${MASTER_IP}"
kubeadm init \
  --apiserver-advertise-address="${MASTER_IP}" \
  --pod-network-cidr="${POD_CIDR}" \
  --cri-socket=unix:///run/containerd/containerd.sock

echo ">>> [master] Configurando kubectl para usuario vagrant"
mkdir -p /home/vagrant/.kube
cp /etc/kubernetes/admin.conf /home/vagrant/.kube/config
chown -R vagrant:vagrant /home/vagrant/.kube

echo ">>> [master] Configurando kubectl para root"
mkdir -p /root/.kube
cp /etc/kubernetes/admin.conf /root/.kube/config

echo ">>> [master] Instalando Flannel (CNI) con --iface=eth1"
curl -fsSL https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml \
  -o /tmp/kube-flannel.yml
sed -i 's|- --kube-subnet-mgr|- --kube-subnet-mgr\n        - --iface=eth1|' /tmp/kube-flannel.yml
KUBECONFIG=/etc/kubernetes/admin.conf kubectl apply -f /tmp/kube-flannel.yml

echo ">>> [master] Generando comando de join para los workers"
kubeadm token create --print-join-command > /vagrant/join.sh
chmod +x /vagrant/join.sh

echo ">>> [master] Copiando admin.conf al host (carpeta /vagrant)"
cp /etc/kubernetes/admin.conf /vagrant/admin.conf
sed -i "s|server: https://.*:6443|server: https://${MASTER_IP}:6443|" /vagrant/admin.conf
chmod 644 /vagrant/admin.conf

echo ">>> [master] Esperando a que los nodos pasen a Ready (puede tardar 1-2 min)"
KUBECONFIG=/etc/kubernetes/admin.conf kubectl wait --for=condition=Ready node/k8s-master --timeout=300s

echo ">>> [master] DONE"
KUBECONFIG=/etc/kubernetes/admin.conf kubectl get nodes -o wide

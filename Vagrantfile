# -*- mode: ruby -*-
# vi: set ft=ruby :

NODES = [
  { name: "k8s-master",  ip: "192.168.56.10", role: "master", mem: 2048, cpus: 2 },
  { name: "k8s-worker1", ip: "192.168.56.11", role: "worker", mem: 2048, cpus: 2 },
  { name: "k8s-worker2", ip: "192.168.56.12", role: "worker", mem: 2048, cpus: 2 },
]

Vagrant.configure("2") do |config|
  config.vm.box = "bento/debian-12"
  config.vm.box_check_update = false

  NODES.each do |node|
    config.vm.define node[:name] do |vm|
      vm.vm.hostname = node[:name]
      vm.vm.network "private_network", ip: node[:ip]

      vm.vm.provider "virtualbox" do |vb|
        vb.name   = node[:name]
        vb.memory = node[:mem]
        vb.cpus   = node[:cpus]
        vb.customize ["modifyvm", :id, "--natdnshostresolver1", "on"]
      end

      vm.vm.provision "shell",
        path: "scripts/common.sh",
        env:  { "NODE_IP" => node[:ip] }

      if node[:role] == "master"
        vm.vm.provision "shell",
          path: "scripts/master.sh",
          env:  { "MASTER_IP" => node[:ip] }
      else
        vm.vm.provision "shell",
          path: "scripts/worker.sh"
      end
    end
  end
end

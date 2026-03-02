terraform {
  required_version = ">= 1.5.0"

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.45"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.4"
    }
  }
}

provider "hcloud" {
  token = var.hcloud_token
}

resource "hcloud_ssh_key" "default" {
  name       = "${var.cluster_name}-key"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "hcloud_network" "private" {
  name     = "${var.cluster_name}-network"
  ip_range = "10.0.0.0/16"
}

resource "hcloud_network_subnet" "subnet" {
  network_id   = hcloud_network.private.id
  type         = "cloud"
  network_zone = "eu-central"
  ip_range     = "10.0.1.0/24"
}

resource "hcloud_firewall" "k3s" {
  name = "${var.cluster_name}-firewall"

  rule {
    direction = "in"
    protocol  = "tcp"
    port      = "22"
    source_ips = [
      "0.0.0.0/0",
      "::/0"
    ]
  }

  rule {
    direction = "in"
    protocol  = "tcp"
    port      = "6443"
    source_ips = [
      "0.0.0.0/0",
      "::/0"
    ]
  }

  rule {
    direction = "in"
    protocol  = "tcp"
    port      = "80"
    source_ips = [
      "0.0.0.0/0",
      "::/0"
    ]
  }

  rule {
    direction = "in"
    protocol  = "tcp"
    port      = "443"
    source_ips = [
      "0.0.0.0/0",
      "::/0"
    ]
  }
}

resource "hcloud_server" "k3s_master" {
  name         = "${var.cluster_name}-master"
  server_type  = var.server_type_master
  image        = "ubuntu-22.04"
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.default.id]
  firewall_ids = [hcloud_firewall.k3s.id]

  network {
    network_id = hcloud_network.private.id
    ip         = "10.0.1.10"
  }

  user_data = templatefile("${path.module}/cloud-init-master.yml", {
    hostname = "${var.cluster_name}-master"
  })

  labels = {
    type    = "k3s-master"
    cluster = var.cluster_name
  }

  depends_on = [hcloud_network_subnet.subnet]
}

resource "hcloud_server" "k3s_workers" {
  count        = var.worker_count
  name         = "${var.cluster_name}-worker-${count.index + 1}"
  server_type  = var.server_type_worker
  image        = "ubuntu-22.04"
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.default.id]
  firewall_ids = [hcloud_firewall.k3s.id]

  network {
    network_id = hcloud_network.private.id
    ip         = "10.0.1.${20 + count.index}"
  }

  user_data = templatefile("${path.module}/cloud-init-worker.yml", {
    hostname = "${var.cluster_name}-worker-${count.index + 1}"
  })

  labels = {
    type    = "k3s-worker"
    cluster = var.cluster_name
  }

  depends_on = [hcloud_network_subnet.subnet]
}

resource "local_file" "ansible_inventory" {
  content = templatefile("${path.module}/templates/inventory.tpl", {
    master_ip          = hcloud_server.k3s_master.ipv4_address
    master_private_ip  = "10.0.1.10"
    worker_ips         = [for w in hcloud_server.k3s_workers : w.ipv4_address]
    worker_private_ips = [for i in range(var.worker_count) : "10.0.1.${20 + i}"]
  })
  filename = "${path.root}/../ansible/inventory/hosts.yml"
}

resource "local_file" "ssh_config" {
  content = templatefile("${path.module}/templates/ssh_config.tpl", {
    master_ip  = hcloud_server.k3s_master.ipv4_address
    worker_ips = [for w in hcloud_server.k3s_workers : w.ipv4_address]
  })
  filename = "${path.root}/../ssh_config"
}

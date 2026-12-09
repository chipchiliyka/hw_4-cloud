terraform {
  required_providers {
    yandex = {
      source = "yandex-cloud/yandex"
    }
  }
}

provider "yandex" {
  cloud_id  = "b1glp9m52v6cs2jg8hf7"
  folder_id = "b1gvu27d1g5j8hf84bpc"
  zone      = "ru-central1-d"
}

resource "yandex_vpc_network" "net" {
  name = "hw4-tf-net"
}

resource "yandex_vpc_subnet" "vm" {
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.1.0.0/24"]
}

resource "yandex_vpc_subnet" "alb" {
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.1.1.0/24"]
}

resource "yandex_vpc_security_group" "backend" {
  name       = "hw4-tf-backend-sg"
  network_id = yandex_vpc_network.net.id

  ingress {
    protocol       = "TCP"
    port           = 8080
    v4_cidr_blocks = ["10.1.1.0/24"]
  }

  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = ["10.1.0.0/24"]
  }

  egress {
    protocol       = "ANY"
    from_port      = 0
    to_port        = 65535
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2204-lts"
}

resource "yandex_compute_instance" "backend" {
  for_each = toset(["vm-1", "vm-2"])
  name     = each.key
  platform_id = "standard-v3"

  resources {
    cores         = 2
    core_fraction = 20
    memory        = 2
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.vm.id
    security_group_ids = [yandex_vpc_security_group.backend.id]
  }

  metadata = {
    ssh-keys  = "ubuntu:${trimspace(file(pathexpand("~/.ssh/yc_hw4.pub")))}"
    user-data = <<-EOT
      #cloud-config
      runcmd:
        - mkdir /w && cd /w && echo "Hello from ${each.key}" > index.html && echo ok > health && nohup python3 -m http.server 8080 >/dev/null 2>&1 &
    EOT
  }
}

resource "yandex_compute_instance" "test" {
  name = "test-vm"
  platform_id = "standard-v3"

  resources {
    cores         = 2
    core_fraction = 20
    memory        = 2
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      type     = "network-ssd"
    }
  }

  network_interface {
    subnet_id = yandex_vpc_subnet.vm.id
    nat       = true
  }

  metadata = {
    ssh-keys = "ubuntu:${trimspace(file(pathexpand("~/.ssh/yc_hw4.pub")))}"
  }
}

resource "yandex_alb_target_group" "tg" {
  name = "hw4-tf-tg"

  dynamic "target" {
    for_each = yandex_compute_instance.backend
    content {
      subnet_id  = yandex_vpc_subnet.vm.id
      ip_address = target.value.network_interface[0].ip_address
    }
  }
}

resource "yandex_alb_backend_group" "bg" {
  name = "hw4-tf-bg"

  http_backend {
    name             = "web"
    port             = 8080
    target_group_ids = [yandex_alb_target_group.tg.id]

    healthcheck {
      timeout  = "1s"
      interval = "2s"
      http_healthcheck {
        path = "/health"
      }
    }
  }
}

resource "yandex_alb_http_router" "router" {
  name = "hw4-tf-router"
}

resource "yandex_alb_virtual_host" "vh" {
  name           = "hw4-tf-vh"
  http_router_id = yandex_alb_http_router.router.id

  route {
    name = "all"
    http_route {
      http_route_action {
        backend_group_id = yandex_alb_backend_group.bg.id
      }
    }
  }
}

resource "yandex_alb_load_balancer" "alb" {
  name       = "hw4-tf-alb"
  network_id = yandex_vpc_network.net.id

  allocation_policy {
    location {
      zone_id   = "ru-central1-d"
      subnet_id = yandex_vpc_subnet.alb.id
    }
  }

  listener {
    name = "http"
    endpoint {
      address {
        external_ipv4_address {}
      }
      ports = [80]
    }
    http {
      handler {
        http_router_id = yandex_alb_http_router.router.id
      }
    }
  }
}

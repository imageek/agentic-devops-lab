resource "kind_cluster" "this" {
  name           = var.cluster_name
  node_image     = var.node_image
  wait_for_ready = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    node {
      role = "control-plane"
      # one extra_port_mappings block per list item. Inside `content`, the current
      # item is named after the block: extra_port_mappings.value
      dynamic "extra_port_mappings" {
        for_each = var.extra_port_mappings
        content {
          container_port = extra_port_mappings.value.container_port
          host_port      = extra_port_mappings.value.host_port
        }
      }
    }

    # A dynamic block writes a nested block once per item in for_each
    # range(2) is [0, 1], so worker_count = 2 means two `node { role = "worker" }` blocks.
    # range(0) is empty, so staging gets none.
    dynamic "node" {
      for_each = range(var.worker_count)
      content {
        role = "worker"
      }
    }
  }
}

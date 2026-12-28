# ─── VCN ─────────────────────────────────────────────────────────────────────
resource "oci_core_vcn" "main" {
  compartment_id = var.compartment_ocid
  display_name   = "${var.project_name}-vcn"
  cidr_blocks    = [var.vcn_cidr]
  dns_label      = var.project_name
  freeform_tags  = var.tags
}

# ─── Gateways ────────────────────────────────────────────────────────────────
resource "oci_core_internet_gateway" "igw" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.project_name}-igw"
  enabled        = true
  freeform_tags  = var.tags
}

# ─── Route tables ────────────────────────────────────────────────────────────
# Shared by both subnets. Free Tier tenancies have a NAT gateway limit of 0, so the
# DB VM reaches the internet (package installs) through the internet gateway too.
resource "oci_core_route_table" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.project_name}-public-rt"
  freeform_tags  = var.tags

  route_rules {
    network_entity_id = oci_core_internet_gateway.igw.id
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
  }
}

# ─── Security Lists (baseline — NSGs handle app-level rules) ─────────────────
resource "oci_core_security_list" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.project_name}-public-sl"
  freeform_tags  = var.tags

  egress_security_rules {
    protocol    = "all"
    destination = "0.0.0.0/0"
  }

  # SSH — restrict to your IP in production (replace 0.0.0.0/0)
  ingress_security_rules {
    protocol = "6" # TCP
    source   = "0.0.0.0/0"
    tcp_options {
      min = 22
      max = 22
    }
  }

  # HTTP
  ingress_security_rules {
    protocol = "6"
    source   = "0.0.0.0/0"
    tcp_options {
      min = 8080
      max = 8080
    }
  }
}

# The DB VM has a public IP (outbound only), so these rules are what keeps it closed:
# no ingress from the internet, and SSH only from the app subnet (jump host).
# PostgreSQL access is granted by the DB NSG below, to the app NSG only.
resource "oci_core_security_list" "db" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.project_name}-db-sl"
  freeform_tags  = var.tags

  egress_security_rules {
    protocol    = "all"
    destination = "0.0.0.0/0"
  }

  ingress_security_rules {
    protocol = "6" # TCP
    source   = var.public_subnet_cidr
    tcp_options {
      min = 22
      max = 22
    }
  }
}

moved {
  from = oci_core_security_list.private
  to   = oci_core_security_list.db
}

# ─── Subnets ─────────────────────────────────────────────────────────────────
resource "oci_core_subnet" "public" {
  compartment_id    = var.compartment_ocid
  vcn_id            = oci_core_vcn.main.id
  display_name      = "${var.project_name}-public-subnet"
  cidr_block        = var.public_subnet_cidr
  dns_label         = "public"
  route_table_id    = oci_core_route_table.public.id
  security_list_ids = [oci_core_security_list.public.id]
  freeform_tags     = var.tags
}

resource "oci_core_subnet" "db" {
  compartment_id    = var.compartment_ocid
  vcn_id            = oci_core_vcn.main.id
  display_name      = "${var.project_name}-db-subnet"
  cidr_block        = var.db_subnet_cidr
  dns_label         = "db"
  route_table_id    = oci_core_route_table.public.id
  security_list_ids = [oci_core_security_list.db.id]
  freeform_tags     = var.tags
}

# ─── Network Security Groups ──────────────────────────────────────────────────
resource "oci_core_network_security_group" "app" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.project_name}-app-nsg"
  freeform_tags  = var.tags
}

resource "oci_core_network_security_group" "db" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.project_name}-db-nsg"
  freeform_tags  = var.tags
}

# DB NSG: only accept PostgreSQL connections from the app NSG
resource "oci_core_network_security_group_security_rule" "db_from_app" {
  network_security_group_id = oci_core_network_security_group.db.id
  direction                 = "INGRESS"
  protocol                  = "6" # TCP
  source_type               = "NETWORK_SECURITY_GROUP"
  source                    = oci_core_network_security_group.app.id

  tcp_options {
    destination_port_range {
      min = 5432
      max = 5432
    }
  }
}

# This module runs a one-time SQL setup script on the DB VM after provisioning.
# It creates the application database and user via SSH + psql.
#
# Prerequisites: the SSH agent must have your private key loaded, or
# set TF_VAR_ssh_private_key_path and adjust the connection block below.

locals {
  # Identifiers and literals are SQL-escaped; the scripts then travel base64-encoded
  # so no character in the password can be interpreted by a shell.
  db_ident   = "\"${replace(var.db_name, "\"", "\"\"")}\""
  user_ident = "\"${replace(var.db_user, "\"", "\"\"")}\""
  db_lit     = "'${replace(var.db_name, "'", "''")}'"
  user_lit   = "'${replace(var.db_user, "'", "''")}'"
  pass_lit   = "'${replace(var.db_password, "'", "''")}'"

  # Idempotent: creates the role and database only if missing
  setup_sql = <<-SQL
    SELECT format('CREATE ROLE %I LOGIN', ${local.user_lit}) WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = ${local.user_lit})\gexec
    ALTER ROLE ${local.user_ident} WITH LOGIN PASSWORD ${local.pass_lit};
    SELECT format('CREATE DATABASE %I OWNER %I', ${local.db_lit}, ${local.user_lit}) WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = ${local.db_lit})\gexec
    GRANT ALL PRIVILEGES ON DATABASE ${local.db_ident} TO ${local.user_ident};
    \connect ${local.db_ident}
    GRANT ALL ON SCHEMA public TO ${local.user_ident};
  SQL
}

resource "null_resource" "pg_setup" {
  triggers = {
    db_vm_id = var.db_vm_id
    db_name  = var.db_name
    db_user  = var.db_user
  }

  provisioner "remote-exec" {
    inline = [
      # Wait for cloud-init to fully complete before doing anything
      "sudo cloud-init status --wait",

      # Wait for PostgreSQL to be ready (up to 5 min)
      "echo 'Waiting for PostgreSQL...'",
      "for i in $(seq 1 30); do pg_isready -h localhost -U postgres && break || sleep 10; done",
      "pg_isready -h localhost -U postgres || (echo 'PostgreSQL did not start in time' && exit 1)",

      # Create user + database and grant permissions
      "set -e",
      "echo '${base64encode(local.setup_sql)}' | base64 -d | sudo -u postgres psql -v ON_ERROR_STOP=1",

      "echo 'PostgreSQL setup complete.'"
    ]

    connection {
      type        = "ssh"
      user        = "opc"
      host        = var.db_private_ip
      private_key = file(var.ssh_private_key_path)

      # Timeouts — fail fast instead of hanging forever
      timeout = "10m"
      agent   = false

      # Jump through app VM since the DB VM only accepts SSH from the app subnet
      bastion_host        = var.app_public_ip
      bastion_user        = "opc"
      bastion_private_key = file(var.ssh_private_key_path)
      bastion_port        = 22
    }
  }
}

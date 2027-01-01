# The broker: a Worker with one Durable Object (broker/broker.ts).

variable "broker_name" {
  description = "Name of the broker's Worker."
  type        = string
  default     = "cantor-broker"
}

variable "workers_subdomain" {
  description = "The account's workers.dev subdomain (dashboard, Workers & Pages). Only used for the CANTOR_BROKER output."
  type        = string
  default     = null
}

variable "broker_pools" {
  description = "Platform ids that something outside the broker can start workers for: their jobs wait for one. An entry may add the capabilities of those workers, separated by spaces."
  type        = list(string)
  default     = []
}

variable "broker_provision_seconds" {
  description = "How long a job for a platform of broker_pools waits for a worker."
  type        = number
  default     = 600
}

# Workers take JavaScript. broker.ts uses only TypeScript syntax that can be erased, so Node can strip it
# and there is no bundler or package to install (Node 22.13 or later).
data "external" "broker_js" {
  program = ["node", "-e", <<-JS
    const { readFileSync } = require("node:fs");
    const { stripTypeScriptTypes } = require("node:module");
    const code = stripTypeScriptTypes(readFileSync(process.argv[1], "utf8"));
    process.stdout.write(JSON.stringify({ code }));
  JS
  , "${path.module}/broker/broker.ts"]
}

resource "random_password" "broker_client_token" {
  length  = 48
  special = false
}

resource "random_password" "broker_worker_token" {
  length  = 48
  special = false
}

resource "random_password" "broker_observer_token" {
  length  = 48
  special = false
}

resource "cloudflare_workers_script" "broker" {
  account_id  = var.account_id
  script_name = var.broker_name
  content     = data.external.broker_js.result.code
  main_module = "broker.js"
  # A later date changes how WebSocket messages are delivered to the code: the date the tests run with.
  compatibility_date = "2025-01-01"

  bindings = [
    { type = "durable_object_namespace", name = "BROKER", class_name = "Broker" },
    # a deployed broker is public: it serves nobody without both token lists
    { type = "plain_text", name = "REQUIRE_TOKENS", text = "1" },
    { type = "plain_text", name = "POOLS", text = join(",", var.broker_pools) },
    { type = "plain_text", name = "PROVISION_SECONDS", text = tostring(var.broker_provision_seconds) },
    { type = "secret_text", name = "CLIENT_TOKENS", text = random_password.broker_client_token.result },
    { type = "secret_text", name = "WORKER_TOKENS", text = random_password.broker_worker_token.result },
    { type = "secret_text", name = "OBSERVER_TOKENS", text = random_password.broker_observer_token.result },
    # Sent also when there are no volunteers ("," names none): a secret that an upload leaves out keeps
    # its former value, and a removed volunteer would still be served.
    {
      type = "secret_text"
      name = "VOLUNTEER_TOKENS"
      text = length(var.volunteers) == 0 ? "," : join(",", [for name in sort(var.volunteers) : "${name}=${random_password.volunteer_broker_token[name].result}"])
    },
  ]

  # SQLite-backed classes are the only ones the Workers Free plan has.
  migrations = {
    new_tag            = "v1"
    new_sqlite_classes = ["Broker"]
  }

  observability = {
    enabled = true
  }
}

resource "cloudflare_workers_script_subdomain" "broker" {
  account_id  = var.account_id
  script_name = cloudflare_workers_script.broker.script_name
  enabled     = true
}

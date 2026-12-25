#!/usr/bin/env python3
"""Prints what Cloudflare measured for the broker, from the GraphQL Analytics API.

Needs CLOUDFLARE_API_TOKEN with the account permission "Account Analytics: Read" and, unless
CLOUDFLARE_ACCOUNT_ID is set, the applied Terraform state of this directory.

    python3 metrics.py [days back, default 1]

The metric names are asked from the API's schema rather than listed here, so every one it has is printed.
Days are UTC, as are the daily limits of the Free plan.
"""
import datetime
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request

DATASETS = [
    "workersInvocationsAdaptive",
    "durableObjectsInvocationsAdaptiveGroups",
    "durableObjectsPeriodicGroups",
]
GROUPS = ["sum", "max", "quantiles"]
DIMENSIONS = ["date", "scriptName", "status"]
# the API refuses a query with more than 35 fields
MAX_FIELDS = 30


def post(query, variables=None):
    request = urllib.request.Request(
        "https://api.cloudflare.com/client/v4/graphql",
        data=json.dumps({"query": query, "variables": variables or {}}).encode(),
        headers={
            "Authorization": "Bearer " + os.environ["CLOUDFLARE_API_TOKEN"],
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            body = json.load(response)
    except urllib.error.HTTPError as error:
        raise RuntimeError(f"HTTP {error.code}: {error.read().decode(errors='replace')}")
    if body.get("errors"):
        raise RuntimeError("; ".join(e.get("message", str(e)) for e in body["errors"]))
    return body["data"]


def named(type_ref):
    while type_ref.get("ofType"):
        type_ref = type_ref["ofType"]
    return type_ref["name"]


def schema():
    ref = "type { name ofType { name ofType { name ofType { name } } } }"
    data = post("{ __schema { types { name fields { name %s } } } }" % ref)
    return {t["name"]: {f["name"]: named(f["type"]) for f in t["fields"] or []} for t in data["__schema"]["types"]}


def selection(types, dataset):
    """The fields to ask of a dataset, or None if the schema has no such dataset."""
    # the account's `settings` has a field of the same name for each dataset: take the type that holds rows
    candidates = (types.get(fields[dataset], {}) for fields in types.values() if dataset in fields)
    row = next((c for c in candidates if any(g in c for g in GROUPS + ["dimensions"])), None)
    if row is None:
        return None
    parts = []
    left = MAX_FIELDS
    # dimensions and totals first: what is cut when the fields run out is the last of the quantiles
    for group in ["dimensions"] + GROUPS:
        if group not in row:
            continue
        names = list(types[row[group]])
        if group == "dimensions":
            names = [n for n in DIMENSIONS if n in names]
        elif group == "quantiles":
            names = [n for n in names if n.endswith(("P50", "P99"))]
            names.sort(key=lambda n: not n.startswith("cpuTime"))
        if names[left:]:
            print("left out of %s: %s" % (group, " ".join(names[left:])))
        names = names[:left]
        left -= len(names)
        if names:
            parts.append("%s { %s }" % (group, " ".join(names)))
    return " ".join(parts)


def account_id():
    if os.environ.get("CLOUDFLARE_ACCOUNT_ID"):
        return os.environ["CLOUDFLARE_ACCOUNT_ID"]
    url = subprocess.run(
        ["terraform", "output", "-raw", "CANTOR_REMOTE_STORE"],
        cwd=os.path.dirname(os.path.abspath(__file__)), check=True, capture_output=True, text=True,
    ).stdout
    return url.split("//")[1].split(".")[0]


def main():
    if not os.environ.get("CLOUDFLARE_API_TOKEN"):
        sys.exit("set CLOUDFLARE_API_TOKEN (see the top of this file)")
    days = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    today = datetime.datetime.now(datetime.timezone.utc).date()
    variables = {"account": account_id(), "since": str(today - datetime.timedelta(days=days))}
    types = schema()
    failed = False
    for dataset in DATASETS:
        print(f"== {dataset} (since {variables['since']} UTC)")
        fields = selection(types, dataset)
        if fields is None:
            print("not in the schema")
            failed = True
            continue
        query = """query ($account: string!, $since: Date!) {
          viewer { accounts(filter: { accountTag: $account }) {
            %s(limit: 1000, filter: { date_geq: $since }) { %s }
          } } }""" % (dataset, fields)
        try:
            accounts = post(query, variables)["viewer"]["accounts"]
        except RuntimeError as error:
            print(f"error: {error}")
            failed = True
            continue
        rows = accounts[0][dataset] if accounts else []
        for row in rows:
            print(json.dumps(row, sort_keys=True))
        if not rows:
            print("no data")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

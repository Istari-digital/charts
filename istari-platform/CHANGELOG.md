# Changelog

Upgrade notes for the istari-platform chart.

## 9.3.0

The chart now gives the registry, identity, MCP and Secure Connection services the cluster-internal URL of every other service the release deploys. This changes the environment variables the chart sets for them.

- The new variables are read by registry and Secure Connection Service 13.0.0, MCP 1.0.0 and identity-service 3.0.0, which 9.0.0 and later already use by default; an install that pins older images must upgrade them.
- The chart no longer sets `ISTARI_DIGITAL_REGISTRY_SERVICE_URL`. It used to hold the registry's cluster-internal URL, which is now in `ISTARI_DIGITAL_REGISTRY_SERVICE_INTERNAL_URL`. An install that reaches the registry without the API gateway sets `ISTARI_DIGITAL_REGISTRY_SERVICE_URL` in the service's env.
- `ISTARI_DIGITAL_API_GATEWAY_SERVICE_INTERNAL_URL` is renamed `ISTARI_DIGITAL_API_INTERNAL_URL`, and is set only when `apiGateway.enabled` is `true`. The old name is no longer set.
- A value you set for any of these variables, through `env`, `extraEnvSecrets` or the Secret named by `secretName`, still takes precedence over the chart's. Remove it unless you need a different URL.
- Earlier versions left behind a ConfigMap whose name ends in `-identity-idp-migrate-defaults` after an `identity.idpMigration` import. The chart no longer uses it, and you can delete it.

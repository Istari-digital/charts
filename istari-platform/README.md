# istari-platform

![Version: 8.0.0](https://img.shields.io/badge/Version-8.0.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 12.x.x](https://img.shields.io/badge/AppVersion-12.x.x-informational?style=flat-square)

An umbrella helm chart used to install all Kubernetes components of the Istari Digital Platform's control plane.

## Installation

>[!NOTE]
>Pulling the chart requires access to Istari Digital's Artifactory.
>Please contact the [Support Team](mailto:support@istaridigital.com) for more information.

Instructions for installing the istari-platform chart are available in the IT Admins section of the [official Istari Documentation](https://docs.istaridigital.com/).

`common.mainFqdn` is **required** — set it to the platform's frontend FQDN. The chart derives every platform host and URL from it and fails to render without it.

## Requirements

| Repository | Name | Version |
|------------|------|---------|
| https://istaridigital.jfrog.io/artifactory/main-helm-local | dgraph-sec | 0.6.1 |
| https://jaegertracing.github.io/helm-charts | jaeger | 4.16.1 |
| https://nats-io.github.io/k8s/helm/charts/ | nats | 2.14.0 |

> [!NOTE]
> The `nats` dependency is **required** and enabled by default (`nats.enabled`, default `true`). Deploying it takes a StorageClass for its JetStream volume plus two Kubernetes Secrets you create yourself — read the `nats` block under [Values](#values) before installing or upgrading.
>
> The `jaeger` and `dgraph-sec` dependencies are **optional** (`jaeger.enabled` / `dgraph-sec.enabled`, default `false`). Disabled subcharts are not rendered at install time. See the corresponding blocks under [Values](#values).

## Identity service

A default install deploys the identity service, the API Gateway and the provisioner, and configures the registry service, the frontend and, when `mcp.enabled` is set, MCP to authenticate through the identity service. The chart cannot create these prerequisites, so they must exist before the identity service starts:

- A Secret named by `identity.secretName` (default `istari-identity`) holding the identity service's PostgreSQL connection string as `ISTARI_DIGITAL_IDENTITY_SERVICE_DATABASE_URL`.
- On a Zitadel-backed install, the Zitadel configurator's Secret. Zitadel-backed installs must add `zitadel-identity-service-env` to `identity.extraEnvSecrets` (the default is `[]`). Run the configurator with `configurator.identity_service_base_url` set to `https://<your-api-host>/identity`, or sign-in through the identity service fails.
- `identity.oidc.provider`, which the chart requires: `zitadel` on a Zitadel-backed install, `local` for local accounts, or the provider you use. Before 8.0.0 an empty provider meant Zitadel, so set it in the upgrade's values.
- On an install whose identity provider is not Zitadel, leave `identity.extraEnvSecrets` at its default `[]` or list your own Secrets, because every listed Secret must exist for the identity service's pods to start.
- DNS and TLS for the API Gateway's host, `api.<mainFqdn>` unless overridden (see [API Gateway](#api-gateway)).

The chart supplies the rest of what a default install needs:

- The identity service's database migration and, on a Zitadel install, the import of Zitadel's organizations, people and tenant administrator grants into the identity service, each as a Helm hook Job. The import requires `identity.migrations.runAsJob: true`, the default.
- The identity service's CORS allowlist, `https://<mainFqdn>`. To allow other origins, set `ISTARI_DIGITAL_IDENTITY_SERVICE_CORS_ALLOWED_ORIGINS`, a comma-separated list, in `identity.env` or in the Secret named by `identity.secretName`. It replaces the chart's value, so include `https://<mainFqdn>`. With `identity.oidc.provider: local` and more than one origin, or allowing all origins (`ISTARI_DIGITAL_IDENTITY_SERVICE_CORS_ALLOW_ALL` or `*`), also set `ISTARI_DIGITAL_IDENTITY_SERVICE_SIGN_IN_URL` in `identity.env` to the web app's sign-in page, or identity-service does not start.
- Through the [provisioner](#provisioner), the registry service's and MCP's client credentials and the identity service's signing and encryption keys.

### Customer identity providers

Okta, Google, and Lastwall integrations are **Preview**, not generally available.

Set `identity.oidc.provider` to one of `zitadel`, `keycloak`, `entra`, `okta`, `pingfederate`, `lastwall` or `google`, or to `local` to use local accounts instead (see [Installing with no identity provider](#installing-with-no-identity-provider)). The chart refuses to render without it. Configure its issuer, client ID, authentication method, and scopes through `identity.oidc` or your existing environment configuration. Empty OIDC values add no chart override, preserving configuration supplied through Secrets and the service's own defaults. Keep client secrets and private keys in `identity.secretName` or `identity.extraEnvSecrets`. Identity Service validates provider-specific requirements at startup.

The migration hook supports switches from Zitadel to `keycloak`, `entra`, `okta`, or `pingfederate`. Set `identity.idpMigration.to` to the provider configured for Identity Service, and explicitly enable the hook for the switch. For Google and Lastwall, prepare authoritative subject mappings with `import-principal-mappings` and set `identity.idpMigration.enabled: false`.

Zitadel imports reconcile on every install and upgrade unless disabled. Inspect import logs and verify the resulting accounts: missing management credentials or partial API reads can finish without a failing exit status.

### Turning the identity service off

The identity service is enabled by default. **If you want to disable it**, set these three values to `false`. A future release will remove this opt-out:

```yaml
identity:
  enabled: false
  clientIntegration:
    enabled: false
provisioner:
  enabled: false
```

The chart then deploys no identity service and no provisioner, whose generated keys serve only the identity service, and the registry service, the frontend and MCP authenticate directly against your identity provider. Setting only `identity.enabled: false` leaves those services configured to use an identity service that is not deployed, so sign-in fails. The API Gateway remains the default route. To disable it too, explicitly configure direct Registry access and upstream authentication for each client, including the frontend's `VITE_FILE_AUTH_ENDPOINT`.

These values keep identity-service off on an install that never enabled it; turning it off after it has been on hasn't been tested.

On an install that sets `trustedCertBundle`, turning the identity service off after it has run turns the `<fullname>-shared-trusted-certs` ConfigMap from a Helm hook into an ordinary release resource, unless the registry service's or the Secure Connection Service's migrations run as Jobs. Helm refuses to adopt the existing ConfigMap (`invalid ownership metadata`), so delete it before the upgrade, or upgrade with `--take-ownership` (Helm 3.17 or later). The same applies to `<fullname>-identity-envvars` when `identity.migrations.runAsJob` changes from `true` to `false`.

## API Gateway

The API Gateway (`apiGateway.enabled`, default `true`) is a reverse proxy that lets clients reach the platform's API services — currently the registry service (the `fileservice` block in values) and the identity service — through **one external API host** instead of one DNS name per service. It routes by path prefix (`/registry`, `/identity`), stripping the prefix before forwarding, and answers 404 for unrecognized paths.

Set `common.mainFqdn` to the platform's frontend FQDN. The API host is `api.<mainFqdn>`, or `common.apiFqdnOverride` when configured. With `apiGateway.enabled: true`, the chart configures the registry service, frontend, and enabled MCP service to use the gateway automatically.

For external client tools using the gateway, set the base URL (`ISTARI_DIGITAL_API_URL`) to `https://<your-api-host>` with no path; clients append `/registry` and `/identity` themselves.

With `apiGateway.enabled: false`, configure each client explicitly for direct Registry access when identity and its client integration are both off. Clients that append `/registry` require a replacement proxy or Ingress that strips that prefix before forwarding to the Registry. Clients configured to call the Registry directly must use its root paths, without the `/registry` prefix.

MCP consumes the gateway as a client; the gateway does not serve MCP requests. No `/mcp` route exists, so `https://<your-api-host>/mcp` returning 404 is expected, not a misconfiguration.

> [!IMPORTANT]
> `apiGateway.enabled` controls API routing. `identity.clientIntegration.enabled` controls whether the registry service, frontend, and MCP authenticate through Identity Service. These settings are independent; the chart configures the services automatically when the gateway is enabled.

Routes for the platform's services are managed by the chart and always present, with no configuration needed. Additional prefixes for in-cluster services the chart does not deploy can be attached via `apiGateway.extraRoutes`. The API Gateway is on by default and required when the identity service is enabled.

Expose it the same way as the registry service: point your external load balancer or existing ingress controller at the API Gateway's `kind: Service` on port 80, terminating TLS there (the API Gateway itself serves plain HTTP and requires no Istio). The chart can also create a Kubernetes Ingress (`apiGateway.ingress`) or Istio VirtualService (`apiGateway.virtualService`) for you. Optional per-request tracing lights up automatically when the bundled Jaeger is enabled (`jaeger.enabled`); see `apiGateway.tracing.enabled`.

## Provisioner

The provisioner (`provisioner.enabled`, default `true`) is a one-shot Job that generates and publishes platform secrets. Today it registers the platform's services as OAuth/OIDC clients against the identity service and writes their credentials into Kubernetes Secrets that the consuming services mount; it may grow to other secret-generation uses in future.

It is an ordinary release resource, not a Helm hook, so it needs no special install, upgrade, or uninstall steps: `helm uninstall` removes the Job and its ServiceAccount, Role, and RoleBinding along with the rest of the release, and because the generated credential Secrets are owned by that ServiceAccount, Kubernetes garbage-collects them with it. Only the Terraform state Secret and its lock Lease persist — the kubernetes backend owns them, outside Helm's release — so a later reinstall resumes from the existing state. The Job reruns automatically whenever its inputs change — the pod template (image, env, mounts), the `backoffLimit`, `activeDeadlineSeconds`, or `serviceAccountAnnotations` values, or `provisioner.rerunToken` — because its name embeds a hash of all of them, so each change produces a new Job that Helm applies while pruning the previous one. Domain changes such as `common.mainFqdn` flow through the services' ConfigMaps directly and don't require the provisioner to rerun. An input that does not change leaves the completed Job in place; a completed provisioner Job is expected and safe to leave, not a sign that anything is wrong.

The services that consume the generated Secrets mount them directly, so their Pods stay in `ContainerCreating` until the provisioner Job has written the Secrets, then start normally. A plain `helm install` or `helm upgrade` returns before this settles, and the release converges on its own. If you install or upgrade with `--wait` (or deploy through a tool that gates on resource health, such as Argo CD), allow enough timeout for the provisioner Job to finish — pulling its image and running Terraform — before the consuming services can report Ready; the default timeout is usually sufficient, but a slow image pull (for example from an air-gapped mirror) may need more — raise `provisioner.activeDeadlineSeconds` (default 180) alongside Helm's `--timeout`, since the Job fails on its own wall-clock deadline no matter how long Helm waits.

To rerun the provisioner without changing any input — for example to re-apply after an identity-service issue was fixed out of band — set `provisioner.rerunToken` to any new value:

```bash
helm upgrade --reuse-values --set provisioner.rerunToken=$(date +%s) <release> <chart>
```

A changed token is itself an input, so this renames the Job and reruns it. The value is arbitrary; only a change from the previous value matters.

When enabled, the provisioner registers a fixed set of clients — registry, frontend, and MCP. The OIDC redirect URIs are derived from `common.mainFqdn`: the frontend at `https://<mainFqdn>` and MCP at `https://mcp.<mainFqdn>/auth/callback` (override the MCP host with `common.mcpFqdnOverride`). To use additional, or entirely different, redirect URIs, set them on the identity service directly via its environment — `ISTARI_DIGITAL_IDENTITY_SERVICE_FRONTEND_REDIRECT_URIS` / `..._MCP_REDIRECT_URIS` — which the identity service reads in preference to the provisioner-supplied defaults.

Only the values the provisioner actually generates come from its Secrets — the registry's private key, the MCP client secret, the registry public key the identity service reads, and the identity service's own token signing key and token encryption key. The remaining deployment-specific identity config (the API gateway URL each service reads and the redirect allowlists the identity service registers) is chart-derived and rendered into the services' own ConfigMaps, ahead of the provisioner Secret and any user-supplied source in `envFrom`, so user overrides still win. The frontend's and MCP's OIDC authority is not emitted as its own variable: both derive it from the API gateway URL the chart already provides, which is always present when identity is enabled. The fixed OIDC client ids are service-level defaults, not chart-injected. The frontend has nothing generated, so it does not mount a provisioner Secret at all.

The identity service's keys come from their own Secret, `<fullname>-identity-keys`, as `ISTARI_DIGITAL_IDENTITY_SERVICE_SIGNING_KEY_ID`, `..._SIGNING_KEY_B64` and `..._TOKEN_ENCRYPTION_KEY_B64`. The same names set in `identity.secretName` override them. The legacy `..._SIGNING_KEY` and `..._TOKEN_ENCRYPTION_KEY` override both, so an installation that sets them keeps its keys; remove them to move to the generated or new-name keys (set `SIGNING_KEY_ID` and `SIGNING_KEY_B64` together). After changing a key in an existing Secret, run `kubectl rollout restart deployment/<fullname>-identity`. If the provisioner's Terraform state is lost, it generates new keys and everyone signs in again.

The provisioner runs under its own ServiceAccount and Role. The mutating verbs on Secrets (`get`/`update`/`patch`/`delete`) are scoped **by name** to only the Secrets the provisioner owns — the generated credential Secrets and its Terraform state Secret — so it can modify just those. `create` and `list` can't be restricted by `resourceNames`, so both are namespace-wide: `create` because the credential and state Secrets are created at runtime with names that don't yet exist when the verb is checked, and `list` because the Terraform kubernetes backend locates its state by label. Namespace-wide `list` returns full Secret objects, so the provisioner can **read** every Secret in the release's namespace, and `create` lets it add Secrets of any name — though it can still modify only its own. If that scope matters for your environment, install the release in a dedicated namespace.

The generated Secret names derive from `provisioner.fullname` — `<fullnameOverride>-provisioner` when `fullnameOverride` is set, `<release>-provisioner` otherwise. Because `fullnameOverride` defaults to `istari`, a second release in the same namespace collides on these names — as it does on every other resource the chart names — unless you give it a distinct `fullnameOverride`. When the provisioner runs in a separate release from a consumer (`provisioner.external`), the two instead agree on the names by sharing the same `fullnameOverride` — two separate releases in one namespace can't share a release name, so the override is the only way to make their Secret names match.

### Rotating the generated secrets

To replace the credentials the provisioner generates, set `provisioner.secretRotationIteration` in your values file to the next integer up (the default is `1`), upgrade, and restart the services that use them once the provisioner Job has completed:

```bash
RELEASE=istari
CHART=istari-platform-8.0.0.tgz
helm upgrade --wait --wait-for-jobs -f istari-values.yaml $RELEASE $CHART
kubectl rollout restart deployment -l app.kubernetes.io/name=istari-platform,app.kubernetes.io/instance=$RELEASE
```

Expect a few minutes of errors while the services restart, after which every signed-in user signs in again. Stored data is unaffected.

## Agent registration

`identity.agentRegistration` registers service agents, for example the Secure Connection Service, with the identity service so they can authenticate with `client_credentials`. Each entry in `agents` runs one hook Job on install and upgrade. On a Zitadel configurator install, these values register the Secure Connection Service:

```yaml
identity:
  enabled: true
  extraEnvSecrets:
  - zitadel-identity-service-env
  migrations:
    runAsJob: true
  agentRegistration:
    enabled: true
    extraEnvSecrets:
    - zitadel-identity-service-env
    agents:
    - name: secure-connection
      keyEnv: ISTARI_DIGITAL_IDENTITY_SERVICE_SCS_AGENT
      usernameEnv: ISTARI_DIGITAL_IDENTITY_SERVICE_SCS_AGENT_USERNAME
      providerName: zitadel
      providerTenantIdEnv: ISTARI_DIGITAL_IDENTITY_SERVICE_SCS_AGENT_PROVIDER_TENANT_ID
      displayName: Secure Connection Service Agent
      platformRoles:
      - secure_connector
```

- `identity.migrations.runAsJob` must be `true`; the chart fails to render otherwise.
- The configurator's `zitadel-identity-service-env` secret is listed twice: under `identity.extraEnvSecrets` for identity-service and the Zitadel import, which reads the management key from it, and under `agentRegistration.extraEnvSecrets` for the registration Job, which mounts only `identity.secretName` and its own list.
- `ISTARI_DIGITAL_IDENTITY_SERVICE_SCS_AGENT` holds the agent's base64-encoded public-only credential blob. Add it to the secret `identity.secretName` names. The identity service never receives the private key.
- `ISTARI_DIGITAL_IDENTITY_SERVICE_SCS_AGENT_USERNAME` and `ISTARI_DIGITAL_IDENTITY_SERVICE_SCS_AGENT_PROVIDER_TENANT_ID` come from that configurator secret.
- The entry leaves out `tenantSlug`, so the agent registers in the tenant the Zitadel import (the `identity.idpMigration` hook, on by default for Zitadel deployments) created for its organization, beside the deployment's people.

| Field | Required | Value |
| --- | --- | --- |
| `name` | Yes | Agent name, used in the Job name and the `istari.digital/agent` label: letters, digits, `-` or `_`, beginning and ending with a letter or digit, at most 63 characters. |
| `keyEnv` | Yes | Env var holding the agent's public-only credential blob. |
| `tenantSlug` | Unless `providerName` and `providerTenantIdEnv` are set, or with `identity.oidc.provider: local`, where it defaults to the default tenant | Tenant to register in; the Job creates it if missing. Leave it out to use the tenant mapped to `providerName` and `providerTenantIdEnv`. |
| `tenantDisplayName` | No | Display name for a tenant the Job creates. Only with `tenantSlug`. |
| `providerName` | With `providerTenantIdEnv` | Upstream identity provider, such as `zitadel`. Not accepted with `identity.oidc.provider: local`; `register-agent` refuses it. |
| `providerTenantIdEnv` | With `providerName` | Env var holding the agent's upstream organization id. Maps the tenant to that organization, so the agent's token carries it for Zitadel role lookups. |
| `usernameEnv` | No | Env var holding the agent's upstream user id, binding the agent to that existing identity. |
| `displayName` | No | Agent display name. |
| `platformRoles` | No | Platform roles, such as `[secure_connector]`, to grant the agent (if active) and other active agents in its tenant with the same username. |

When an env var an entry names is empty or unset, the Job skips that step instead of failing, so the release stays green before the secret exists; an entry with `tenantSlug` still creates its empty tenant. The exception: an entry without `tenantSlug` fails when its `providerTenantIdEnv` value is empty or unset.

The Jobs use the identity service's `nodeSelector`, `affinity`, `tolerations`, security contexts and image pull secrets.

### If registration fails

- **"is already linked to tenant":** the entry sets `tenantSlug` and `providerName`, but the import already mapped that organization to a different tenant. Remove `tenantSlug` and `tenantDisplayName`, or set `tenantSlug` to that tenant's slug, and upgrade again. The failed run leaves an empty tenant under the requested slug, which you can deactivate.
- **No tenant mapped to the organization:** an entry without `tenantSlug` needs one, which the import normally creates. When the import is turned off, set `tenantSlug`.

## Installing with no identity provider

With `identity.oidc.provider: local`, people sign in with local accounts stored in identity-service instead of through an external identity provider. The chart creates the first platform admin during `helm install`. Use it for a new install. The install can move to an identity provider later; see [Moving to an identity provider](#moving-to-an-identity-provider).

> The commands below assume the default `fullnameOverride`, `istari`. If you set another value, replace `istari` with it; if you set it empty, use the release name. With a prefix longer than 32 characters, the chart shortens the names and adds a hash. Use the Secret name from the `helm install` notes, and find the Job with `kubectl get jobs -n <namespace>`; its name ends in `-local-admin-bootstrap`.

### Requirements

- One Helm release must deploy every platform service you run, including the API gateway. A release that deploys a service without the gateway fails to render, and releases that each enable the gateway conflict over its resources.
- `identity.tag` must be 2.5.0 or later. With `identity.oidc.provider: local` or `identity.localAccounts.firstAdmin.email` set, the chart refuses to render with an older tag.
- `frontend.tag` must be 9.1.0 or later. With `identity.oidc.provider: local` or `identity.localAccounts.firstAdmin.email` set, the chart refuses to render with an older tag, because older web apps have no local sign-in pages.

### Required values

```yaml
identity:
  enabled: true
  clientIntegration:
    enabled: true
  migrations:
    runAsJob: true
  oidc:
    provider: local
  localAccounts:
    firstAdmin:
      email: admin@example.com
apiGateway:
  enabled: true
```

The chart refuses to render with `local` unless each of these is set:

- `identity.enabled: true`, so identity-service runs in the same release.
- `frontend.enabled: true`, because people sign in with a local password only on the web app's sign-in page, MCP sign-ins included. identity-service sends sign-ins to `/sign-in` on its CORS origin, `https://<common.mainFqdn>`; to use another page, or when the CORS list holds more than one origin or allows all origins (`ISTARI_DIGITAL_IDENTITY_SERVICE_CORS_ALLOW_ALL` or `*`), set `ISTARI_DIGITAL_IDENTITY_SERVICE_SIGN_IN_URL` in `identity.env`.
- `identity.clientIntegration.enabled: true`, so registry-service, the frontend and MCP sign people in through identity-service.
- `apiGateway.enabled: true`, so the chart gives those services their identity-service settings.
- `identity.migrations.runAsJob: true`, so the database schema exists before the hook creates the admin.
- `identity.trustedProxies`, because identity-service does not start without it. See [Client addresses and the sign-in limit](#client-addresses-and-the-sign-in-limit).

An `ISTARI_DIGITAL_IDENTITY_SERVICE_SIGN_IN_PROVIDER` entry in `identity.env` overrides `identity.oidc.provider` only as a literal value. The chart refuses to render with one set through `valueFrom` or a `$(VAR)` reference or with no value, or in `identity.migrations.env` or `identity.agentRegistration.env`.

Set `identity.localAccounts.firstAdmin.email` on a new install: the hook creates that person as the first platform admin. Without an active platform admin, identity-service warns at startup.

The admin joins the tenant in `identity.localAccounts.firstAdmin.tenant`, default `default`. Leave it at `default`: it must name an existing tenant, and on a new install only `default` exists.

identity-service ignores the other `identity.oidc` values under `local`, logging each one it ignores, so they can stay set for a later move to a provider. Leave `identity.idpMigration` off: under `local`, `migrate-idp` does nothing in import mode and refuses to move people while local accounts exist.

If the cluster also runs Zitadel and `istari-zitadel-configurator`:

- Leave registry-service's Zitadel settings and Secrets as they are, including its Zitadel domain.
- Remove `zitadel-identity-service-env` from `identity.extraEnvSecrets`, and from `identity.secretName` if it names it. identity-service ignores the OIDC settings in that Secret and warns about each one at every start. Add it back when you move to Zitadel.

The web app and the API must be on the same site, meaning the same registrable domain, such as `istari.example.com` and `api.istari.example.com`. identity-service checks this at startup and refuses to start otherwise, so `common.apiFqdnOverride` must share `common.mainFqdn`'s registrable domain.

### Choosing the first admin's password

Skip this to have the hook generate a temporary password. For that, set `identity.localAccounts.firstAdmin.email` at `helm install`. If you set it on a `helm upgrade` instead, supply the password with `passwordSecret.name` (the steps below); otherwise the hook fails and its log asks you to create the Secret or supply a password.

1. Create a Secret holding the password in the release's namespace, before `helm install`.
2. Set `identity.localAccounts.firstAdmin.passwordSecret.name` to the Secret's name, and `passwordSecret.key` if the key is not `password`.

The password must meet the minimum length in `identity.localAccounts.passwordMinLength`. The admin still changes it at first sign-in. A password Secret set after the admin exists has no effect.

Keep the Secret while `passwordSecret.name` is set. The hook reads it on every install and upgrade, and does not start without it.

### The Secure Connection Service

Skip this if `secureConnection.enabled` is false.

With `local`, the chart points the Secure Connection Service at identity-service, since client integration and the API gateway are already required there.

The Secure Connection Service needs a credential that identity-service accepts, registered as an agent. Do these steps once, before the `helm install` or `helm upgrade` that enables the service. You need docker, jq, openssl and kubectl.

1. Generate the credential with the identity-service image. Use the same tag as `identity.tag`.

   ```bash
   mkdir creds
   docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/creds:/out" \
     --entrypoint /gen-agent-credentials \
     istaridigital.jfrog.io/customer-docker/identity-service:2.5.0 \
     -out /out/credentials.json -agent-id secure-connection-agent
   ```

2. Store the file in a Secret for the service:

   ```bash
   kubectl create secret generic secure-connection-credentials -n <namespace> \
     --from-literal=ISTARI_DIGITAL_IDENTITY_SERVICE_CLIENT_CREDENTIALS="$(base64 < creds/credentials.json | tr -d '\n')"
   ```

3. Make a copy with the same `clientId` and `keyId` but only the public key, and store it in a second Secret for registration. Registration then never holds the service's private key.

   ```bash
   jq --arg key "$(jq -r .key creds/credentials.json | openssl pkey -pubout)" '.key = $key' \
     creds/credentials.json > creds/credentials-public.json
   kubectl create secret generic secure-connection-registration -n <namespace> \
     --from-literal=ISTARI_DIGITAL_IDENTITY_SERVICE_CLIENT_CREDENTIALS="$(base64 < creds/credentials-public.json | tr -d '\n')"
   ```

4. Add these values:

   ```yaml
   secureConnection:
     enabled: true
     extraEnvSecrets:
     - secure-connection-credentials
   identity:
     agentRegistration:
       enabled: true
       extraEnvSecrets:
       - secure-connection-registration
       agents:
       - name: secure-connection
         keyEnv: ISTARI_DIGITAL_IDENTITY_SERVICE_CLIENT_CREDENTIALS
         platformRoles:
         - secure_connector
   ```

   `name` only labels the registration Job; the agent's identity comes from the credential. The agent joins the installation's default tenant, `default` on a new install, unless the entry sets `tenantSlug`. [Agent registration](#agent-registration) describes the other fields.

5. Delete `creds/`, which holds the private key.

If the service's Secret is missing, its pods do not start. If the registration Secret is missing, the agent is not registered and identity-service refuses the service's token requests.

### Terms of Service and Privacy Policy links

The web app's sign-in pages end with links to your Terms of Service and Privacy Policy when these are set:

```yaml
identity:
  localAccounts:
    tosLink: https://example.com/terms-of-service
    privacyLink: https://example.com/privacy-policy
```

They match `configurator.tos_link` and `configurator.privacy_link` in istari-zitadel-configurator, which set the same links on Zitadel's sign-in pages.

### Client addresses and the sign-in limit

identity-service limits sign-in attempts per client address (`identity.localAccounts.signInRateLimit`). Unless it can see each person's address, everyone shares that one limit. Under `local`, identity-service does not start without `identity.trustedProxies`. Set these before installing:

- `apiGateway.trustedProxies` to the CIDR ranges of the ingress controller and load balancer in front of the API gateway.
- `identity.trustedProxies` to the same ranges plus the API gateway pods' addresses. Pod addresses change, so this is usually the pod network's range. When clients connect to identity-service directly rather than through a proxy, use `127.0.0.1`. With an Istio sidecar in front of identity-service, include `127.0.0.6`.

If `apiGateway.trustedProxies` is empty, the gateway sends identity-service the load balancer's address for every request. Everyone then shares one sign-in limit, and one client can make sign-in fail with HTTP 429 for everyone. Set it to the load balancer and ingress controller in front of the gateway.

If `identity.trustedProxies` includes the pod network, set `identity.networkPolicy.enabled: true`. Otherwise any pod that can reach identity-service counts as a proxy, so it can send a false client address on every request, slip past the per-address sign-in limit, and lock any person's password after `signInDisableAfter` failures. The policy admits only this release's own pods: the API gateway and the backends that call identity-service directly. It needs a CNI that enforces NetworkPolicy. Add your metrics scraper to `identity.networkPolicy.extraIngress`, and the ingress controller or Istio ingress gateway when you use `identity.ingress` or `identity.virtualService`.

This applies to traffic that reaches identity-service through the chart's API gateway. If you expose identity-service through `identity.ingress` or `identity.virtualService`, or run it with an Istio sidecar, set `identity.trustedProxies` to the proxies on that path. With a sidecar the list must include `127.0.0.6`, the address the sidecar connects from, or every client shares one sign-in limit per replica. Left empty there, a client can claim any address.

### Installing and signing in as the first admin

If you chose the password, skip steps 2 and 4.

1. Run `helm install`. A hook creates the admin as a local platform admin. Unless you chose the password, it writes a temporary password to the Secret `istari-identity-local-admin-password`. If `helm install` fails at the hook, read its log:

   ```bash
   kubectl logs -n <namespace> job/istari-identity-local-admin-bootstrap
   ```

2. Read the password:

   ```bash
   kubectl get secret istari-identity-local-admin-password -n <namespace> \
     -o jsonpath='{.data.password}' | base64 -d
   ```

3. Sign in with the admin's email and this password, and choose a new password when asked. If not used, the temporary password expires after the lifetime in `identity.localAccounts.tempPasswordTtl`.

4. Delete the Secret:

   ```bash
   kubectl delete secret istari-identity-local-admin-password -n <namespace>
   ```

If you deploy with Argo CD or a similar tool, read the password before the next sync. These tools run install hooks on every sync. Each sync recreates the Secret empty and leaves the admin unchanged, so a password nobody read is lost. Issue a new one with `reset-password`, below.

### Recovering a locked-out admin

identity-service disables a password after the number of consecutive failed sign-ins in `identity.localAccounts.signInDisableAfter`. If the only admin's password is disabled, lost, or expired before first use, issue a new temporary password:

```bash
kubectl exec -n <namespace> deploy/istari-identity -- /reset-password \
  -email <admin email> \
  -database-url-env ISTARI_DIGITAL_IDENTITY_SERVICE_DATABASE_URL
```

The command prints the new password once. It also re-enables a disabled password and ends the admin's sessions. Access tokens already issued stay valid until they expire, 15 minutes by default.

### Moving to an identity provider

People keep their principals, roles and keys when the install moves to an identity provider. On its first start with a provider, identity-service links each local person to the provider by email, ends their local sessions and sets their password aside. Each person then signs in through the provider with the same email.

1. Create each person at the provider with the email they use on Istari. To list them:

   ```bash
   kubectl exec -n <namespace> deploy/istari-identity -- /list-people \
     -database-url-env ISTARI_DIGITAL_IDENTITY_SERVICE_DATABASE_URL
   ```

2. Meet the provider's prerequisites. identity-service refuses to start without them, and its error says what to add:
   - Zitadel and Keycloak: map each tenant that has local people to its organization or realm:

     ```bash
     kubectl exec -n <namespace> deploy/istari-identity -- /create-tenant -slug <tenant slug> \
       -provider-name <zitadel or keycloak> -provider-tenant-id <the tenant's id at the provider> \
       -database-url-env ISTARI_DIGITAL_IDENTITY_SERVICE_DATABASE_URL
     ```

   - Entra: set `ISTARI_DIGITAL_IDENTITY_SERVICE_ALLOW_UNVERIFIED_EMAIL_LINKING` to `true` for the move. Set it back to `false` once everyone has signed in: while it is on, an Entra account that asserts a person's email can take over their identity.
   - Lastwall links nobody by email. Link each person with `import-principal-mappings`, giving `local` as the old provider and the person's principal ID as the old subject.
3. Change the values, then run `helm upgrade`:
   - Set `identity.oidc.provider` and the provider's other `identity.oidc` values.
   - Set `identity.idpMigration.enabled: false`. The chart cannot tell this upgrade from a Zitadel install's, and would otherwise run the Zitadel import.
   - For Zitadel, add `zitadel-identity-service-env` back to `identity.extraEnvSecrets`.
   - In `identity.agentRegistration`, give each agent without `tenantSlug` the tenant it joined, the default tenant. With a provider, the chart requires `tenantSlug` or `providerName`.
   - If the Secure Connection Service runs, keep it signing in through identity-service, since its credential is an identity-service agent's. The chart sets this only under `local`, so add it to `secureConnection.env`:

     ```yaml
     secureConnection:
       env:
         - name: ISTARI_DIGITAL_IDENTITY_ROUTER_ENABLED
           value: "true"
         - name: ISTARI_DIGITAL_IDENTITY_ROUTER_URL
           value: https://<API host>/identity
     ```
4. Confirm that people can sign in through the provider.
5. Delete the set-aside passwords. This step is required:

   ```bash
   kubectl exec -n <namespace> deploy/istari-identity -- /purge-local-passwords \
     -all -database-url-env ISTARI_DIGITAL_IDENTITY_SERVICE_DATABASE_URL
   ```

   Until you run it, identity-service warns at every start, and every kept password works again whenever `identity.oidc.provider` is set to `local`, including by mistake.

### Falling back to local accounts

If the identity provider fails, change the values, then run `helm upgrade`:

1. Set `identity.oidc.provider: local`.
2. Set `identity.trustedProxies`, which `local` requires; see [Client addresses and the sign-in limit](#client-addresses-and-the-sign-in-limit).
3. In `identity.agentRegistration.agents`, for each entry that sets `providerName`, set `tenantSlug` to the tenant it joined and remove `providerName` and `providerTenantIdEnv`. The chart refuses to render otherwise.

People whose passwords were not deleted sign in with them again, and sessions from the provider stop refreshing.

A kept password also readmits anyone deprovisioned only at the provider. Before falling back, check people with `list-people` and deactivate anyone who should not return from the People list in the web app.

If the passwords were deleted, find an admin and issue a temporary password:

```bash
kubectl exec -n <namespace> deploy/istari-identity -- /list-people -platform-admins \
  -database-url-env ISTARI_DIGITAL_IDENTITY_SERVICE_DATABASE_URL
kubectl exec -n <namespace> deploy/istari-identity -- /reset-password -email <admin email> \
  -database-url-env ISTARI_DIGITAL_IDENTITY_SERVICE_DATABASE_URL
```

To return to the provider, set it again, keep `identity.idpMigration.enabled: false` and run `helm upgrade`. People sign in through the links made on the first move.

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| apiGateway.affinity | object | `{}` | Affinity |
| apiGateway.autoscaling.cpuUtilization | int | `80` | Average CPU utilization percentage. Set to `null` to disable. |
| apiGateway.autoscaling.enabled | bool | `false` | Enable/Disable autoscaling |
| apiGateway.autoscaling.maxReplicas | int | `3` | Maximum number of replicas |
| apiGateway.autoscaling.memoryUtilization | int | `80` | Average Memory utilization percentage. Set to `null` to disable. |
| apiGateway.autoscaling.minReplicas | int | `2` | Minimum number of replicas. Defaults to 2 for the same reason as `apiGateway.replicaCount`: the API Gateway is the single entry point for all routed traffic. |
| apiGateway.commonLabels | object | `{}` | Additional labels to add to all of this service's resources |
| apiGateway.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true,"runAsNonRoot":true,"runAsUser":65532}` | Primary container's security context. Unlike the other services, the root filesystem is read-only: Caddy only writes to the XDG state dirs, which the chart mounts as emptyDirs. |
| apiGateway.deploymentAnnotations | object | `{}` | Additional annotations to add to the deployment |
| apiGateway.enabled | bool | `true` | Enable / Disable the whole deployment |
| apiGateway.env | list | `[]` | Environment variables for the proxy container, with the same schema as a pod container's `env:` block (e.g. `- name: FOO` / `  value: bar`). Not needed for a standard deployment; used for advanced setups such as exporting traces to your own collector (see `apiGateway.tracing.enabled`). |
| apiGateway.extraEnvConfigMaps | list | `[]` | Extra ConfigMaps whose entries become environment variables in the proxy container (listed in `envFrom` after any chart-injected defaults and before the user-specified Secrets, so those Secrets win on duplicate keys). |
| apiGateway.extraEnvSecrets | list | `[]` | Names of Kubernetes Secrets whose keys become environment variables in the proxy container. Not needed for a standard deployment. (Unlike the other services, the API Gateway has no separate `secretName` — this list is the only Secret mechanism.) |
| apiGateway.extraRoutes | list | `[]` | Additional path-prefix routes served alongside the chart-managed ones, for reaching in-cluster services this chart does not deploy. Each entry maps a URL path prefix to a Kubernetes Service in the same namespace as this release (cross-namespace and FQDN targets are not supported): the API Gateway matches the prefix and everything under it (never other prefixes that merely share its leading characters), strips it, and forwards the request to `service:port` over plain HTTP. A prefix must start with `/`, must not end with `/`, may use letters, digits, `-`, `_`, and `/` segment separators, and may not duplicate a chart-managed route or the reserved `/healthz` — invalid entries fail the render. When prefixes overlap, the longest match wins. Most deployments should leave this empty: routes for platform services are built into the chart and appear automatically. |
| apiGateway.image | string | `"istaridigital.com/caddy-fips"` | Image name. The combination of registry, image, and tag will be used to pull the image. Defaults to the Chainguard FIPS Caddy variant in the Istari customer-docker JFrog repo, pulled with the same credentials as the rest of the chart. The `istaridigital.com/` path segment is part of the repository path — not a typo. |
| apiGateway.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy |
| apiGateway.ingress.annotations | object | `{}` | Annotations on the Ingress. Use this for controller-specific behavior (cert-manager, nginx, ALB, etc.). |
| apiGateway.ingress.className | string | `""` | `ingressClassName` on the Ingress. Leave empty to use the cluster's default IngressClass. |
| apiGateway.ingress.enabled | bool | `false` | Create a Kubernetes Ingress for this service. The cluster must have an Ingress controller (nginx, ALB / EKS Auto Mode, GCE, Traefik, etc.) that watches the chosen IngressClass. |
| apiGateway.ingress.hosts | list | `[]` | One entry per `spec.rules[]`. Empty by default so that enabling the Ingress without supplying your real API hostname fails the render instead of shipping a rule for a hostname that isn't yours. `host` is optional within an entry — omit it to match any hostname. |
| apiGateway.ingress.labels | object | `{}` | Additional labels on the Ingress (in addition to the standard api-gateway labels). |
| apiGateway.ingress.servicePort | int | `80` | Service port the Ingress targets. Defaults to 80. |
| apiGateway.ingress.tls | list | `[]` | TLS configuration; passed through to `spec.tls[]` verbatim. TLS terminates at the Ingress controller — the API Gateway behind it serves plain HTTP. Example: `tls: [{hosts: [api.customer-domain.com], secretName: api-tls-cert}]`, where the Secret is a standard TLS Secret (`kubectl create secret tls ...`) or is issued by cert-manager via annotations above. |
| apiGateway.listen | int | `8080` | Port the proxy container listens on. The API Gateway's `kind: Service` receives traffic on port 80 and forwards it here; you should never need to change this. |
| apiGateway.nodeSelector | object | `{}` | Node selector |
| apiGateway.podAnnotations | object | `{}` | Additional annotations to add to pods |
| apiGateway.podLabels | object | `{}` | Additional labels to add to pods |
| apiGateway.podSecurityContext | object | `{"fsGroup":65532}` | Pod security context |
| apiGateway.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Registry URL for images. The combination of registry, image, and tag will be used to pull the image. |
| apiGateway.replicaCount | int | `2` | Replica count. Defaults to 2, unlike the other services: the API Gateway is the single entry point for all routed traffic, so one pod failing (or rolling during an upgrade) must not sever every routed service at once. Whenever the effective minimum replica count (this value, or `autoscaling.minReplicas` when autoscaling) is 2 or more, the chart also creates a PodDisruptionBudget keeping at least one API Gateway pod up through node drains; at 1 replica no budget is created, so drains are never blocked. |
| apiGateway.resources.limits.cpu | string | `nil` | CPU limit (e.g. `500m`). Consider leaving unset — a throttled API Gateway slows every routed request. |
| apiGateway.resources.limits.memory | string | `nil` | Memory limit (e.g. `256Mi`). |
| apiGateway.resources.requests.cpu | string | `nil` | CPU request (e.g. `100m`). Required for CPU-based autoscaling. |
| apiGateway.resources.requests.memory | string | `nil` | Memory request (e.g. `128Mi`). Required for memory-based autoscaling. |
| apiGateway.serviceAccountAnnotations | object | `{}` | Additional annotations to apply to the service account |
| apiGateway.serviceAnnotations | object | `{}` | Additional annotations to apply to the service, note the following annotations for duplicate keys. |
| apiGateway.serviceType | string | `"ClusterIP"` | Service Type. Available options are ClusterIP, NodePort, LoadBalancer, ExternalName. |
| apiGateway.tag | string | `"2.11.7"` | Image tag. The combination of registry, image, and tag will be used to pull the image. |
| apiGateway.tolerations | list | `[]` | Tolerations. Example:  ``` tolerations: - "effect": "NoSchedule"   "key": "istari.k8s.io/role"   "operator": "Equal"   "value": "main" ``` |
| apiGateway.topologySpreadConstraints | list/null | `null` (chart-managed soft spread across nodes) | Topology spread constraints for API Gateway pods. Leave unset (`null`) for the chart default: a soft preference (`whenUnsatisfiable: ScheduleAnyway`) to spread replicas across nodes, so one node failure doesn't take every API Gateway pod down while clusters with a single node still schedule normally. Set `[]` to disable, or supply your own list — entries must include their own `labelSelector`. |
| apiGateway.tracing.enabled | bool/null | `null` (automatic: follows `jaeger.enabled`) | Whether the API Gateway records a trace for each request it proxies. Leave unset (`null`) for automatic behavior: tracing turns on when `jaeger.enabled` is true and stays off otherwise — no other configuration is needed. Set `false` to keep tracing off even with Jaeger deployed, or `true` (advanced) to export traces to your own OpenTelemetry collector, which also requires providing `OTEL_EXPORTER_OTLP_ENDPOINT` — via `apiGateway.env`, a ConfigMap in `apiGateway.extraEnvConfigMaps`, or a Secret in `apiGateway.extraEnvSecrets`. If you rely on a ConfigMap or Secret, make sure it actually contains `OTEL_EXPORTER_OTLP_ENDPOINT`: the chart cannot inspect their contents, and without the variable traces are silently dropped. The chart exports over gRPC by default; a collector that only accepts OTLP/HTTP additionally needs `OTEL_EXPORTER_OTLP_PROTOCOL: http/protobuf` in `apiGateway.env`. |
| apiGateway.trustedProxies | list | `[]` | IP addresses or CIDR ranges of the proxies in front of the API gateway, such as the ingress controller and load balancer. For requests from these addresses, the gateway keeps their `X-Forwarded-For` and appends the connecting proxy's address, so services behind it see the client's address. For any other request, or when the list is empty, it replaces the header with the connecting address. Left empty, every client of identity-service shares one sign-in limit (see [Client addresses and the sign-in limit](#client-addresses-and-the-sign-in-limit)). |
| apiGateway.virtualService.annotations | object | `{}` | Annotations on the VirtualService. |
| apiGateway.virtualService.enabled | bool | `false` | Create an Istio VirtualService for this service. Requires Istio installed in the cluster with the `networking.istio.io/v1` CRD (Istio 1.22+). |
| apiGateway.virtualService.gateways | list | `[]` | `spec.gateways[]` — Gateway resources to attach to. Use `<namespace>/<gateway-name>` to reference a Gateway in another namespace. Leave empty for mesh-internal traffic only. |
| apiGateway.virtualService.hosts | list | `[]` | `spec.hosts[]` — DNS names this VirtualService matches (FQDNs, or short names for mesh-internal traffic). Empty by default so that enabling the VirtualService without supplying your real hostname(s) fails the render instead of shipping a route for a hostname that isn't yours. |
| apiGateway.virtualService.labels | object | `{}` | Additional labels on the VirtualService (in addition to the standard api-gateway labels). |
| apiGateway.volumeMounts | list | `[]` | Volume Mounts for pod containers |
| apiGateway.volumes | list | `[]` | Pod Volumes |
| common | object | (see fields below) | Chart-wide settings shared across services. |
| common.apiFqdnOverride | string | `""` | Override the API gateway host outright, e.g. `api.istari.customer-domain.com`. Empty uses the default, `api.<mainFqdn>`. |
| common.mainFqdn | string | `""` | **Required** platform host — the frontend FQDN, e.g. `istari.customer-domain.com`. The API gateway and mcp hosts default to subdomains of it. Drives the `ISTARI_DIGITAL_API_URL` the services receive and the OIDC redirect URIs the provisioner registers. The chart fails to render with an empty value, since every platform host and URL derives from it. |
| common.mcpFqdnOverride | string | `""` | Override the mcp host outright. Empty uses the default, `mcp.<mainFqdn>`. |
| commonLabels | object | `{}` | Additional labels to add to all resources of all services |
| dgraph-sec.alpha.acl.bootstrap.enabled | bool | `false` | Run the ACL bootstrap/reconciler Job. |
| dgraph-sec.alpha.acl.bootstrap.existingSecret | string | `""` | Secret holding groot and user passwords for the bootstrap Job. |
| dgraph-sec.alpha.acl.bootstrap.grootPasswordSecretKey | string | `"groot_password"` | Key in the Secret holding groot's rotated password. |
| dgraph-sec.alpha.acl.bootstrap.groups | list | `[]` | ACL groups to ensure, with predicate rules. |
| dgraph-sec.alpha.acl.bootstrap.rotation | string | `""` | Opaque rotation token to force re-running the reconciler on upgrade. |
| dgraph-sec.alpha.acl.bootstrap.users | list | `[]` |  |
| dgraph-sec.alpha.acl.enabled | bool | `false` | Enable Dgraph ACL on alpha (--acl secret-file=…). |
| dgraph-sec.alpha.acl.existingSecret | string | `""` | Pre-created Secret holding the HMAC; empty means the chart creates one from `file`. |
| dgraph-sec.alpha.acl.secretFile | string | `"hmac_secret_file"` | Filename/key of the HMAC secret mounted at /dgraph/acl/<secretFile>. |
| dgraph-sec.alpha.antiAffinity | string | `"hard"` |  |
| dgraph-sec.alpha.extraEnvs[0].name | string | `"GOGC"` |  |
| dgraph-sec.alpha.extraEnvs[0].value | string | `"50"` |  |
| dgraph-sec.alpha.extraEnvs[1].name | string | `"GOMEMLIMIT"` |  |
| dgraph-sec.alpha.extraEnvs[1].value | string | `"8GiB"` |  |
| dgraph-sec.alpha.extraFlags | string | `"--cache \"size-mb=4096; percentage=40,40,20;\""` |  |
| dgraph-sec.alpha.logLevel | string | `"normal"` |  |
| dgraph-sec.alpha.nodeSelector | object | `{}` | Node selector for alpha pod scheduling. |
| dgraph-sec.alpha.persistence.enabled | bool | `false` | Enable persistent storage for alpha data. |
| dgraph-sec.alpha.replicaCount | int | `3` |  |
| dgraph-sec.alpha.resources.limits.memory | string | `"10Gi"` |  |
| dgraph-sec.alpha.resources.requests.cpu | string | `"2000m"` |  |
| dgraph-sec.alpha.resources.requests.memory | string | `"10Gi"` |  |
| dgraph-sec.alpha.tolerations | list | `[]` | Tolerations for alpha pod scheduling. |
| dgraph-sec.backups.full.enabled | bool | `true` |  |
| dgraph-sec.backups.full.schedule | string | `"0 0 * * *"` |  |
| dgraph-sec.backups.incremental.enabled | bool | `true` |  |
| dgraph-sec.backups.incremental.schedule | string | `"0 1-23 * * *"` |  |
| dgraph-sec.enabled | bool | `false` | Enable / Disable the dgraph-sec subchart. When `false`, the subchart is not rendered at all. |
| dgraph-sec.fullnameOverride | string | `"dgraph-sec"` | Override the resource name prefix. Production uses `dgraph-sec` so Services are `dgraph-sec-alpha`, etc. |
| dgraph-sec.image.registry | string | `"istaridigital.jfrog.io"` |  |
| dgraph-sec.image.repository | string | `"main-docker-local/dgraph-sec"` |  |
| dgraph-sec.image.tag | string | `"v25.3.7-sec.0.2.2"` |  |
| dgraph-sec.imagePullSecrets[0].name | string | `"docker-pull-secret"` |  |
| dgraph-sec.preUpgradeHook.enabled | bool | `false` |  |
| dgraph-sec.ratel.enabled | bool | `false` |  |
| dgraph-sec.zero.antiAffinity | string | `"hard"` |  |
| dgraph-sec.zero.logLevel | string | `"normal"` |  |
| dgraph-sec.zero.nodeSelector | object | `{}` | Node selector for zero pod scheduling. |
| dgraph-sec.zero.persistence.enabled | bool | `false` | Enable persistent storage for zero data. |
| dgraph-sec.zero.replicaCount | int | `3` |  |
| dgraph-sec.zero.resources.limits.memory | string | `"2Gi"` |  |
| dgraph-sec.zero.resources.requests.cpu | string | `"500m"` |  |
| dgraph-sec.zero.resources.requests.memory | string | `"2Gi"` |  |
| dgraph-sec.zero.shardReplicaCount | int | `3` |  |
| dgraph-sec.zero.tolerations | list | `[]` | Tolerations for zero pod scheduling. |
| docs.affinity | object | `{}` | Affinity |
| docs.autoscaling.cpuUtilization | int | `80` | Average CPU utilization percentage. Set to `null` to disable. |
| docs.autoscaling.enabled | bool | `false` | Enable/Disable autoscaling |
| docs.autoscaling.maxReplicas | int | `2` | Maximum number of replicas |
| docs.autoscaling.memoryUtilization | int | `80` | Average Memory utilization percentage. Set to `null` to disable. |
| docs.autoscaling.minReplicas | int | `1` | Minimum number of replicas |
| docs.commonLabels | object | `{}` | Additional labels to add to all of this service's resources |
| docs.containerSecurityContext | object | `{"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":false,"runAsNonRoot":true,"runAsUser":1000}` | Primary container's security context |
| docs.deploymentAnnotations | object | `{}` | Additional annotations to add to the deployment |
| docs.enabled | bool | `false` | Enable / Disable the whole deployment |
| docs.env | list | `[]` |  |
| docs.extraEnvConfigMaps | list | `[]` | Extra ConfigMaps whose entries become environment variables (listed in `envFrom` after any chart-injected defaults and before the user-specified Secrets, so those Secrets win on duplicate keys). |
| docs.extraEnvSecrets | list | `[]` | Extra secrets to mount in the pod. The secrets should contain the environment variables required by the service. |
| docs.image | string | `"docs-service"` | Image name. The combination of registry, image, and tag will be used to pull the image. |
| docs.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy |
| docs.ingress.annotations | object | `{}` | Annotations on the Ingress. Use this for controller-specific behavior (cert-manager, nginx, ALB, etc.). |
| docs.ingress.className | string | `""` | `ingressClassName` on the Ingress. Leave empty to use the cluster's default IngressClass. |
| docs.ingress.enabled | bool | `false` | Create a Kubernetes Ingress for this service. The cluster must have an Ingress controller (nginx, ALB / EKS Auto Mode, GCE, Traefik, etc.) that watches the chosen IngressClass. |
| docs.ingress.hosts | list | `[{"host":"docs.istari.customer-domain.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | One entry per `spec.rules[]`. `host` is optional — when omitted, the rule matches any host. |
| docs.ingress.labels | object | `{}` | Additional labels on the Ingress (in addition to the standard docs labels). |
| docs.ingress.servicePort | int | `80` | Service port the Ingress targets. Defaults to 80. |
| docs.ingress.tls | list | `[]` | TLS configuration; passed through to `spec.tls[]` verbatim. |
| docs.nodeSelector | object | `{}` | Node selector |
| docs.podAnnotations | object | `{}` | Additional annotations to add to pods |
| docs.podLabels | object | `{}` | Additional labels to add to pods |
| docs.podSecurityContext | object | `{"fsGroup":2000}` | Pod security context |
| docs.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Registry URL for images. The combination of registry, image, and tag will be used to pull the image. |
| docs.replicaCount | int | `1` | Replica count |
| docs.resources | object | `{}` |  |
| docs.restartPolicy | string | `"Always"` | Restart policy |
| docs.serviceAccountAnnotations | object | `{}` | Additional annotations to apply to the service account |
| docs.serviceAnnotations | object | `{}` | Additional annotations to apply to the service, note the following annotations for duplicate keys. |
| docs.serviceType | string | `"ClusterIP"` | Service Type. Available options are ClusterIP, NodePort, LoadBalancer, ExternalName. |
| docs.tag | string | `"6.15.0"` | Image tag. The combination of registry, image, and tag will be used to pull the image. |
| docs.tolerations | list | `[]` | Tolerations. Example:  ``` tolerations: - "effect": "NoSchedule"   "key": "istari.k8s.io/role"   "operator": "Equal"   "value": "main" ``` |
| docs.virtualService.annotations | object | `{}` | Annotations on the VirtualService. |
| docs.virtualService.enabled | bool | `false` | Create an Istio VirtualService for this service. Requires Istio installed in the cluster with the `networking.istio.io/v1` CRD (Istio 1.22+). |
| docs.virtualService.gateways | list | `[]` | `spec.gateways[]` — Gateway resources to attach to. Use `<namespace>/<gateway-name>` to reference a Gateway in another namespace. Leave empty for mesh-internal traffic only. |
| docs.virtualService.hosts | list | `["docs.example.com"]` | `spec.hosts[]` — DNS names this VirtualService matches (FQDNs, or short names for mesh-internal traffic). The default below is an EXAMPLE — you MUST replace it with your actual hostname(s) before enabling the VirtualService. Clearing this list while `enabled: true` will cause the chart to fail to render. |
| docs.virtualService.labels | object | `{}` | Additional labels on the VirtualService (in addition to the standard docs labels). |
| docs.volumeMounts | list | `[]` | Volume Mounts for pod containers |
| docs.volumes | list | `[]` | Pod Volumes |
| fileservice.affinity | object | `{}` | Affinity |
| fileservice.autoscaling.cpuUtilization | int | `80` | Average CPU utilization percentage. Set to `null` to disable. |
| fileservice.autoscaling.enabled | bool | `false` | Enable/Disable autoscaling |
| fileservice.autoscaling.maxReplicas | int | `2` | Maximum number of replicas |
| fileservice.autoscaling.memoryUtilization | int | `80` | Average Memory utilization percentage. Set to `null` to disable. |
| fileservice.autoscaling.minReplicas | int | `1` | Minimum number of replicas |
| fileservice.commonLabels | object | `{}` | Additional labels to add to all of this service's resources |
| fileservice.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":false,"runAsNonRoot":true,"runAsUser":65532}` | Primary container's security context |
| fileservice.deploymentAnnotations | object | `{}` | Additional annotations to add to the deployment |
| fileservice.enabled | bool | `true` | Enable / Disable the whole deployment |
| fileservice.env | list | `[]` |  |
| fileservice.extraEnvConfigMaps | list | `[]` | Extra ConfigMaps whose entries become environment variables (listed in `envFrom` after any chart-injected defaults and before the user-specified Secrets, so those Secrets win on duplicate keys). |
| fileservice.extraEnvSecrets | list | `[]` | Extra secrets to mount in the pod. The secrets should contain the environment variables required by the service. |
| fileservice.image | string | `"fileservice2"` | Image name. The combination of registry, image, and tag will be used to pull the image. |
| fileservice.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy |
| fileservice.ingress.annotations | object | `{}` | Annotations on the Ingress. Use this for controller-specific behavior (cert-manager, nginx, ALB, etc.). |
| fileservice.ingress.className | string | `""` | `ingressClassName` on the Ingress. Leave empty to use the cluster's default IngressClass. |
| fileservice.ingress.enabled | bool | `false` | Create a Kubernetes Ingress for this service. The cluster must have an Ingress controller (nginx, ALB / EKS Auto Mode, GCE, Traefik, etc.) that watches the chosen IngressClass. |
| fileservice.ingress.hosts | list | `[{"host":"registry.istari.customer-domain.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | One entry per `spec.rules[]`. `host` is optional — when omitted, the rule matches any host. |
| fileservice.ingress.labels | object | `{}` | Additional labels on the Ingress (in addition to the standard fileservice labels). |
| fileservice.ingress.servicePort | int | `80` | Service port the Ingress targets. Defaults to 80. |
| fileservice.ingress.tls | list | `[]` | TLS configuration; passed through to `spec.tls[]` verbatim. |
| fileservice.migrations.autoCleanupSuccessfulJob | bool | `true` | Automatically clean up the successful migration hook `Job` by including **`hook-succeeded`** in `helm.sh/hook-delete-policy` (alongside `before-hook-creation`). When `true`, Helm may remove the Job after the migration succeeds (less clutter; logs are shorter-lived on the cluster). When `false`, only `before-hook-creation` is set, so the completed Job (and its Pods) remain until the next install or upgrade replaces the hook—useful for auditing or inspecting migration logs. |
| fileservice.migrations.backoffLimit | int | `0` | `spec.backoffLimit` for the migration `Job` (number of retries after a failed Pod). `0` means no retries. |
| fileservice.migrations.env | list | `[]` | Extra environment variables for the migration workloads only (the `db-migrate` Job, or the `init-db` init container when `runAsJob` is `false`), rendered after the service-level `env` — on duplicate names, these win. |
| fileservice.migrations.podAnnotations | object | `{}` | Annotations for the migration Job Pod template only — the chart defaults `sidecar.istio.io/inject: "false"` here so these one-shot Job pods do not get a (never-exiting) Istio sidecar; your entries merge over that default, so set it to `"true"` to re-enable injection. |
| fileservice.migrations.podLabels | object | `{}` | Extra labels for the migration Job Pod template only (in addition to the standard fileservice labels). |
| fileservice.migrations.runAsJob | bool | `false` | Run Alembic database migrations as a Helm `pre-install` / `pre-upgrade` Job instead of a Deployment `initContainer`. When `true`, a `Job` runs `alembic upgrade head` once per release before the fileservice Deployment rolls out; the fileservice `ServiceAccount` is annotated with the same hooks so it exists before the Job runs. When `false`, migrations run in an `initContainer` on each fileservice Pod before the main container starts (legacy behavior). |
| fileservice.nodeSelector | object | `{}` | Node selector |
| fileservice.podAnnotations | object | `{}` | Additional annotations to add to pods |
| fileservice.podLabels | object | `{}` | Additional labels to add to pods |
| fileservice.podSecurityContext | object | `{"fsGroup":65532}` | Pod security context |
| fileservice.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Registry URL for images. The combination of registry, image, and tag will be used to pull the image. |
| fileservice.replicaCount | int | `1` | Replica count |
| fileservice.resources | object | `{"limits":{"memory":"8Gi"},"requests":{"cpu":"3","memory":"8Gi"}}` | Set CPU/memory requests; no CPU limit (CFS throttling), memory limit == request. |
| fileservice.restartPolicy | string | `"Always"` | Restart policy |
| fileservice.secretName | string | `"istari-fileservice"` | Secret name. The secret should contain the environment variables required by the service. |
| fileservice.serviceAccountAnnotations | object | `{}` | Additional annotations to apply to the service account |
| fileservice.serviceAnnotations | object | `{}` | Additional annotations to apply to the service, note the following annotations for duplicate keys. |
| fileservice.serviceType | string | `"ClusterIP"` | Service Type. Available options are ClusterIP, NodePort, LoadBalancer, ExternalName. |
| fileservice.tag | string | `"12.0.1"` | Image tag. The combination of registry, image, and tag will be used to pull the image. |
| fileservice.tolerations | list | `[]` | Tolerations. Example:  ``` tolerations: - "effect": "NoSchedule"   "key": "istari.k8s.io/role"   "operator": "Equal"   "value": "main" ``` |
| fileservice.virtualService.annotations | object | `{}` | Annotations on the VirtualService. |
| fileservice.virtualService.enabled | bool | `false` | Create an Istio VirtualService for this service. Requires Istio installed in the cluster with the `networking.istio.io/v1` CRD (Istio 1.22+). |
| fileservice.virtualService.gateways | list | `[]` | `spec.gateways[]` — Gateway resources to attach to. Use `<namespace>/<gateway-name>` to reference a Gateway in another namespace. Leave empty for mesh-internal traffic only. |
| fileservice.virtualService.hosts | list | `["registry.example.com"]` | `spec.hosts[]` — DNS names this VirtualService matches (FQDNs, or short names for mesh-internal traffic). The default below is an EXAMPLE — you MUST replace it with your actual hostname(s) before enabling the VirtualService. Clearing this list while `enabled: true` will cause the chart to fail to render. |
| fileservice.virtualService.labels | object | `{}` | Additional labels on the VirtualService (in addition to the standard fileservice labels). |
| fileservice.volumeMounts | list | `[]` | Volume Mounts for pod containers |
| fileservice.volumes | list | `[]` | Pod Volumes |
| frontend.affinity | object | `{}` | Affinity |
| frontend.autoscaling.cpuUtilization | int | `80` | Average CPU utilization percentage. Set to `null` to disable. |
| frontend.autoscaling.enabled | bool | `false` | Enable/Disable autoscaling |
| frontend.autoscaling.maxReplicas | int | `3` | Maximum number of replicas |
| frontend.autoscaling.memoryUtilization | int | `80` | Average Memory utilization percentage. Set to `null` to disable. |
| frontend.autoscaling.minReplicas | int | `1` | Minimum number of replicas |
| frontend.commonLabels | object | `{}` | Additional labels to add to all of this service's resources |
| frontend.containerSecurityContext | object | `{"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":false,"runAsNonRoot":true,"runAsUser":65532}` | Primary container's security context |
| frontend.deploymentAnnotations | object | `{}` | Additional annotations to add to the deployment |
| frontend.enabled | bool | `true` | Enable / Disable the whole deployment |
| frontend.env | list | `[]` |  |
| frontend.extraEnvConfigMaps | list | `[]` | Extra ConfigMaps whose entries become environment variables (listed in `envFrom` after any chart-injected defaults and before the user-specified Secrets, so those Secrets win on duplicate keys). |
| frontend.extraEnvSecrets | list | `[]` | Extra secrets to mount in the pod. The secrets should contain the environment variables required by the service. |
| frontend.image | string | `"frontend-service"` | Image name. The combination of registry, image, and tag will be used to pull the image. |
| frontend.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy |
| frontend.ingress.annotations | object | `{}` | Annotations on the Ingress. Use this for controller-specific behavior: cert-manager (`cert-manager.io/cluster-issuer`), nginx (`nginx.ingress.kubernetes.io/*`), ALB (`alb.ingress.kubernetes.io/scheme`, `target-type`, `certificate-arn`, `group.name`, `group.order`), etc. |
| frontend.ingress.className | string | `""` | `ingressClassName` on the Ingress. Leave empty to use the cluster's default IngressClass (the one annotated `ingressclass.kubernetes.io/is-default-class: "true"`). |
| frontend.ingress.enabled | bool | `false` | Create a Kubernetes Ingress for this service. The cluster must have an Ingress controller (nginx, ALB / EKS Auto Mode, GCE, Traefik, etc.) that watches the chosen IngressClass. |
| frontend.ingress.hosts | list | `[{"host":"istari.customer-domain.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | One entry per `spec.rules[]`. `host` is optional — when omitted, the rule matches any host (per the Kubernetes Ingress API and the EKS Auto Mode ALB example). |
| frontend.ingress.labels | object | `{}` | Additional labels on the Ingress (in addition to the standard frontend labels). |
| frontend.ingress.servicePort | int | `80` | Service port the Ingress targets. Defaults to 80, the port every service in this chart exposes. |
| frontend.ingress.tls | list | `[]` | TLS configuration; passed through to `spec.tls[]` verbatim. Secrets must exist (or be created via cert-manager annotations). |
| frontend.nodeSelector | object | `{}` | Node selector |
| frontend.podAnnotations | object | `{}` | Additional annotations to add to pods |
| frontend.podLabels | object | `{}` | Additional labels to add to pods |
| frontend.podSecurityContext | object | `{"fsGroup":65532}` | Pod security context |
| frontend.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Registry URL for images. The combination of registry, image, and tag will be used to pull the image. |
| frontend.replicaCount | int | `1` | Replica count |
| frontend.resources | object | `{"limits":{"memory":"256Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Set CPU/memory requests; no CPU limit (CFS throttling), memory limit == request. |
| frontend.restartPolicy | string | `"Always"` | Restart policy |
| frontend.secretName | string | `"istari-frontend"` | Secret name. The secret should contain the environment variables required by the service. |
| frontend.serviceAccountAnnotations | object | `{}` | Additional annotations to apply to the service account |
| frontend.serviceAnnotations | object | `{}` | Additional annotations to apply to the service, note the following annotations for duplicate keys. |
| frontend.serviceType | string | `"ClusterIP"` | Service Type. Available options are ClusterIP, NodePort, LoadBalancer, ExternalName. |
| frontend.tag | string | `"9.1.0"` | Image tag. The combination of registry, image, and tag will be used to pull the image. With `identity.oidc.provider: local` or `identity.localAccounts.firstAdmin.email` set, must be 9.1.0 or later. |
| frontend.tolerations | list | `[]` | Tolerations. Example:  ``` tolerations: - "effect": "NoSchedule"   "key": "istari.k8s.io/role"   "operator": "Equal"   "value": "main" ``` |
| frontend.virtualService.annotations | object | `{}` | Annotations on the VirtualService. |
| frontend.virtualService.enabled | bool | `false` | Create an Istio VirtualService for this service. Requires Istio installed in the cluster with the `networking.istio.io/v1` CRD (Istio 1.22+). |
| frontend.virtualService.gateways | list | `[]` | `spec.gateways[]` — Gateway resources to attach to. Use `<namespace>/<gateway-name>` to reference a Gateway in another namespace. Leave empty for mesh-internal traffic only. |
| frontend.virtualService.hosts | list | `["istari.example.com"]` | `spec.hosts[]` — DNS names this VirtualService matches (FQDNs, or short names for mesh-internal traffic). The default below is an EXAMPLE — you MUST replace it with your actual hostname(s) before enabling the VirtualService. Clearing this list while `enabled: true` will cause the chart to fail to render. |
| frontend.virtualService.labels | object | `{}` | Additional labels on the VirtualService (in addition to the standard frontend labels). |
| frontend.volumeMounts | list | `[]` | Volume Mounts for pod containers |
| frontend.volumes | list | `[]` | Pod Volumes |
| fullnameOverride | string | `"istari"` | Override the prefix used for resource names, which defaults to the chart name (istari-platform). |
| identity.affinity | object | `{}` | Affinity |
| identity.agentRegistration | object | (see fields below) | Registers service agents, such as the Secure Connection Service, with the Identity Service on every install and upgrade, so they can authenticate with `client_credentials`. Each entry in `agents` runs one hook Job, which reads the agent's inputs from env vars in `identity.secretName` and `extraEnvSecrets`. Renders only when `identity.enabled` and `enabled` are `true` and `agents` is not empty. See [Agent registration](#agent-registration) for an example. |
| identity.agentRegistration.agents | list | `[]` | Agents to register, one Job each. Each entry names an agent and the env vars holding its inputs; fields ending in `Env` take an env var name, not a value. For the Secure Connection Service, copy the example under [Agent registration](#agent-registration), which also lists every field. |
| identity.agentRegistration.autoCleanupSuccessfulJob | bool | `true` | Automatically clean up successful registration hook `Job`s by including **`hook-succeeded`** in `helm.sh/hook-delete-policy` (alongside `before-hook-creation`). |
| identity.agentRegistration.backoffLimit | int | `6` | `spec.backoffLimit` for each registration Job (retries after a failed Pod). |
| identity.agentRegistration.enabled | bool | `false` | Whether to render the agent-registration Jobs. Requires `identity.migrations.runAsJob: true`; rendering fails otherwise. Safe to leave on: an entry whose secret is not provisioned yet skips registration and leaves the release green, so the secret, not this flag, switches an agent on. |
| identity.agentRegistration.env | list | `[]` | Extra environment variables applied to BOTH containers of every agent Job (the `create-tenant` init container and the `register-agent` container), rendered after the service-level `env` — on duplicate names, these win. The chart injects the downward-API building blocks (each container gets its own `CONTAINER_NAME`) but no `OTEL_*` default, since these Jobs do not initialize the OTEL SDK. Set common Job variables here; if you wire tracing yourself, an `OTEL_RESOURCE_ATTRIBUTES` referencing `$(CONTAINER_NAME)` keeps each container's correct name from the one shared list. |
| identity.agentRegistration.extraEnvSecrets | list | `[]` | Extra secrets to mount (via `envFrom`) into every agent Job, in addition to `identity.secretName`. Use this to supply the secret(s) holding the agents' credential blobs and (from the istari-zitadel-configurator) their username / org id — the same pattern services use with `secretName` + `extraEnvSecrets`. Each is mounted `optional`, so a not-yet-provisioned secret leaves the release green (the CLIs no-op on the resulting empty values). |
| identity.agentRegistration.podAnnotations | object | `{}` | Annotations for the registration Job Pod templates only — the chart defaults `sidecar.istio.io/inject: "false"` here so these one-shot Job pods do not get a (never-exiting) Istio sidecar; your entries merge over that default, so set it to `"true"` to re-enable injection. |
| identity.agentRegistration.podLabels | object | `{}` | Extra labels for the registration Job Pod templates only. |
| identity.agentRegistration.resources | object | `{}` | Resources for the registration Job containers. |
| identity.autoscaling.cpuUtilization | int | `80` | Average CPU utilization percentage. Set to `null` to disable. |
| identity.autoscaling.enabled | bool | `false` | Enable/Disable autoscaling |
| identity.autoscaling.maxReplicas | int | `2` | Maximum number of replicas |
| identity.autoscaling.memoryUtilization | int | `80` | Average Memory utilization percentage. Set to `null` to disable. |
| identity.autoscaling.minReplicas | int | `1` | Minimum number of replicas |
| identity.clientIntegration | object | (see fields below) | Settings for whether clients in THIS release authenticate through the identity-service. Independent of `enabled` above: `enabled` DEPLOYS the identity-service; `clientIntegration.enabled` moves CLIENTS (the registry, the frontend, and MCP once its credential is provisioned) onto it. |
| identity.clientIntegration.enabled | bool | `true` | Whether the registry, the frontend and MCP authenticate through identity-service. Under local accounts (`identity.oidc.provider: local`) with the API gateway, the Secure Connection Service does too, while with an identity provider it keeps its current routing. A release that turns identity-service off sets this to `false` too. |
| identity.commonLabels | object | `{}` | Additional labels to add to all of this service's resources |
| identity.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":false,"runAsNonRoot":true,"runAsUser":65532}` | Primary container's security context |
| identity.deploymentAnnotations | object | `{}` | Additional annotations to add to the deployment |
| identity.enabled | bool | `true` | Enable / Disable the whole deployment |
| identity.env | list | `[]` |  |
| identity.extraEnvConfigMaps | list | `[]` | Extra ConfigMaps whose entries become environment variables (listed in `envFrom` after any chart-injected defaults and before the user-specified Secrets, so those Secrets win on duplicate keys). |
| identity.extraEnvSecrets | list | `[]` | Extra secrets to mount in the pod and in the migration and import Jobs; Zitadel-backed installs must add `zitadel-identity-service-env`. |
| identity.idpMigration | object | (see fields below) | Hook (weight 10) that imports Zitadel organizations, people, and tenant-administrator grants, or prepares a switch from Zitadel. Imports reconcile on every install and upgrade within the management credential's organization membership scope. Missing management credentials or partial API reads can finish without a failing status; inspect logs and verify expected accounts and grants. Both operations require `identity.migrations.runAsJob: true` so the database schema exists first. The import precedes agent registration: a newly registered Secure Connection Service agent needs its `secure_connector` role from `register-agent -platform-role` or `grant-platform-role`. Use `create-tenant` if a tenant is needed before the next import. |
| identity.idpMigration.autoCleanupSuccessfulJob | bool | `true` | Automatically clean up the successful hook Job by adding `hook-succeeded` to `helm.sh/hook-delete-policy`. |
| identity.idpMigration.backoffLimit | int | `3` | `spec.backoffLimit` for the Job (retries after a failed Pod). A few retries ride out transient IdP-API hiccups. |
| identity.idpMigration.credentialEnv | string | `"ISTARI_DIGITAL_IDENTITY_SERVICE_ZITADEL_MANAGER_KEY"` | Env var holding the outgoing-IdP viewer credential (the least-privilege service-account key identity already provisions). Inherited, never re-declared. |
| identity.idpMigration.databaseUrlEnv | string | `"ISTARI_DIGITAL_IDENTITY_SERVICE_DATABASE_URL"` | Env var (in the mounted secret/config) holding the PostgreSQL connection string. Inherited, never re-declared — no new plaintext env vars. |
| identity.idpMigration.dryRun | bool | `false` | Print what would be migrated without writing, forwarded to every phase (tenants → roles → users). |
| identity.idpMigration.enabled | bool | unset | Unset (the default): import when the deployment stays on Zitadel, and do nothing otherwise. `true`: also required to switch to another identity provider; once the release that switches has succeeded, unset it or set `false`, because nothing records a finished switch, so the hook would rerun it on every upgrade and fail once `fromIssuer` stops resolving. `false`: never render the hook, skipping the import deliberately. |
| identity.idpMigration.env | list | `[]` | Extra environment variables for the migration Job only, rendered after the service-level `env` (on duplicate names, these win). |
| identity.idpMigration.extraEnvSecrets | list | `[]` | Extra secrets mounted (via `envFrom`, each `optional`) into the migration Job only, after `identity.secretName` and `identity.extraEnvSecrets`, which the Job also mounts. |
| identity.idpMigration.from | string | `"zitadel"` | Outgoing IdP provider to enumerate (only `zitadel` is supported today; any other value fails rendering). |
| identity.idpMigration.fromIssuer | string | `""` | Outgoing (Zitadel) issuer URL, reachable at pre-upgrade time. **Required to switch providers.** For the import, empty passes `$(ISTARI_DIGITAL_IDENTITY_SERVICE_OIDC_ISSUER)`, which Kubernetes expands from the Job's environment: `identity.oidc.issuer`, the Secrets the Job mounts and `identity.env`, with the same precedence as the identity Deployment. identity-service cannot start without that variable, so it is set on every working install. |
| identity.idpMigration.podAnnotations | object | `{}` | Annotations for the migration Job Pod template only — the chart defaults `sidecar.istio.io/inject: "false"` here so these one-shot Job pods do not get a (never-exiting) Istio sidecar; your entries merge over that default, so set it to `"true"` to re-enable injection. |
| identity.idpMigration.podLabels | object | `{}` | Extra labels for the migration Job Pod template only. |
| identity.idpMigration.resources | object | `{}` | Resource requests/limits for the migration Job. |
| identity.idpMigration.slugPrefix | string | `""` | Optional slug prefix for derived tenants; forwarded to bootstrap-tenants. Leave it empty for the import, so tenant slugs follow the Zitadel organization names. |
| identity.idpMigration.to | string | `""` | Target provider: `zitadel` to import, or `keycloak`, `entra`, `okta`, or `pingfederate` to switch. Required for a switch. When empty, use the last `ISTARI_DIGITAL_IDENTITY_SERVICE_SIGN_IN_PROVIDER` entry in `identity.env`, then `identity.oidc.provider`. Set the target to the provider configured for Identity Service. Google and Lastwall require explicit subject mapping with the hook disabled. Prepare the destination's subject mappings or pending registrations before cutover; the hook does not discover incoming subject IDs. |
| identity.image | string | `"identity-service"` | Image name. The combination of registry, image, and tag will be used to pull the image. |
| identity.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy |
| identity.ingress.annotations | object | `{}` | Annotations on the Ingress. Use this for controller-specific behavior (cert-manager, nginx, ALB, etc.). |
| identity.ingress.className | string | `""` | `ingressClassName` on the Ingress. Leave empty to use the cluster's default IngressClass. |
| identity.ingress.enabled | bool | `false` | Create a Kubernetes Ingress for this service. The cluster must have an Ingress controller (nginx, ALB / EKS Auto Mode, GCE, Traefik, etc.) that watches the chosen IngressClass. |
| identity.ingress.hosts | list | `[{"host":"identity.istari.customer-domain.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | One entry per `spec.rules[]`. `host` is optional — when omitted, the rule matches any host. |
| identity.ingress.labels | object | `{}` | Additional labels on the Ingress (in addition to the standard Identity Service labels). |
| identity.ingress.servicePort | int | `80` | Service port the Ingress targets. Defaults to 80. |
| identity.ingress.tls | list | `[]` | TLS configuration; passed through to `spec.tls[]` verbatim. |
| identity.localAccounts | object | (see fields below) | identity-service's password and sign-in settings, used only with `identity.oidc.provider: local`, and the first platform admin (`firstAdmin`). Each renders only when set; unset keeps identity-service's own default. With an identity provider configured, identity-service logs that a set value is ignored. |
| identity.localAccounts.firstAdmin | object | (see fields below) | The first platform admin, created as a local account. Set it on a new install with `identity.oidc.provider: local`; identity-service warns at startup when local accounts have no active platform admin. See [Installing with no identity provider](#installing-with-no-identity-provider). |
| identity.localAccounts.firstAdmin.email | string | `""` | Email of the first platform admin. With `identity.oidc.provider: local`, a pre-install and pre-upgrade hook creates this person as a local platform admin when no active platform admin exists and nobody holds the email. With an identity provider, the hook creates nobody. Requires `identity.tag` 2.5.0 or later. |
| identity.localAccounts.firstAdmin.familyName | string | `""` | Family name of the first platform admin. At most 200 characters. |
| identity.localAccounts.firstAdmin.givenName | string | `""` | Given name of the first platform admin, shown with the family name instead of the email. At most 200 characters. |
| identity.localAccounts.firstAdmin.passwordSecret | object | (see fields below) | An existing Secret holding a password you choose for the first admin, who must change it at first sign-in. Create it before installing, and keep it while `name` is set: the hook reads it on every install and upgrade. Leave `name` empty to have the hook generate a temporary password and write it to the Secret `<fullnameOverride, or the release name when that is empty>-identity-local-admin-password`, shortened with a hash past 63 characters, under the key `password`. The chart creates that Secret on `helm install` only. |
| identity.localAccounts.firstAdmin.passwordSecret.key | string | `"password"` | Key in the Secret. |
| identity.localAccounts.firstAdmin.passwordSecret.name | string | `""` | Name of the Secret. |
| identity.localAccounts.firstAdmin.podAnnotations | object | `{}` | Annotations for the first-admin hook Job's Pod template only. The chart defaults `sidecar.istio.io/inject: "false"` here so the one-shot Pod gets no Istio sidecar; your entries merge over that default. |
| identity.localAccounts.firstAdmin.resources | object | `{}` | Resource requests/limits for the first-admin hook Job. |
| identity.localAccounts.firstAdmin.tenant | string | `"default"` | Slug of the tenant the first platform admin joins. It must exist when the hook creates the admin; on a new install only `default` exists. |
| identity.localAccounts.passwordBlocklistFile | string | no extra list | Path to a UTF-8 file of extra forbidden passwords, one per line, added to the built-in list. Mount the file with `identity.volumes` and `identity.volumeMounts`. |
| identity.localAccounts.passwordHashConcurrency | int | the container's CPU limit, set by identity-service | Password hashes one replica computes at once, 1 to 1024. |
| identity.localAccounts.passwordMinLength | int | 15, set by identity-service | Fewest characters a password may have, 8 to 128. |
| identity.localAccounts.privacyLink | string | no link | URL of the Privacy Policy link at the foot of the web app's sign-in pages, opened in a new tab. Used only with `identity.oidc.provider: local`. |
| identity.localAccounts.signInDisableAfter | int | 100, set by identity-service | Consecutive failed sign-ins that disable the password until an administrator resets it, 3 to 100. |
| identity.localAccounts.signInRateLimit | int | 30, set by identity-service | Sign-in and password-change attempts one client address may make per minute, per replica, 1 to 10000. |
| identity.localAccounts.signInThrottleAfter | int | 5, set by identity-service | Consecutive failed sign-ins before each further attempt is delayed, 1 to 100. |
| identity.localAccounts.tempPasswordTtl | string | `168h`, set by identity-service | How long a temporary password stays usable, as a Go duration. |
| identity.localAccounts.tosLink | string | no link | URL of the Terms of Service link at the foot of the web app's sign-in pages, opened in a new tab. Used only with `identity.oidc.provider: local`. |
| identity.migrations.autoCleanupSuccessfulJob | bool | `true` | Automatically clean up the successful migration hook `Job` by including **`hook-succeeded`** in `helm.sh/hook-delete-policy` (alongside `before-hook-creation`). When `true`, Helm may remove the Job after the migration succeeds (less clutter; logs are shorter-lived on the cluster). When `false`, only `before-hook-creation` is set, so the completed Job (and its Pods) remain until the next install or upgrade replaces the hook—useful for auditing or inspecting migration logs. |
| identity.migrations.backoffLimit | int | `0` | `spec.backoffLimit` for the migration `Job` (number of retries after a failed Pod). `0` means no retries. |
| identity.migrations.env | list | `[]` | Extra environment variables for the migration workloads only (the `db-migrate` Job, or the `init-db` init container when `runAsJob` is `false`), rendered after the service-level `env` — on duplicate names, these win. |
| identity.migrations.podAnnotations | object | `{}` | Annotations for the migration Job Pod template only — the chart defaults `sidecar.istio.io/inject: "false"` here so these one-shot Job pods do not get a (never-exiting) Istio sidecar; your entries merge over that default, so set it to `"true"` to re-enable injection. |
| identity.migrations.podLabels | object | `{}` | Extra labels for the migration Job Pod template only (in addition to the standard Identity Service labels). |
| identity.migrations.resources | object | `{"limits":{"cpu":"500m","memory":"1Gi"},"requests":{"cpu":"500m","memory":"1Gi"}}` | Resources for migration containers, used by both the Deployment `initContainer` and the Helm hook `Job`. |
| identity.migrations.runAsJob | bool | `true` | Run database migrations as a Helm `pre-install` / `pre-upgrade` Job instead of a Deployment `initContainer`. When `true`, a `Job` runs `/migrate` once per release before the Identity Service Deployment rolls out; the Identity Service `ServiceAccount` and env `ConfigMap` are annotated with the same hooks so they exist before the Job runs. When `false`, migrations run in an `initContainer` on each Identity Service Pod before the main container starts (legacy behavior). |
| identity.networkPolicy | object | (see fields below) | A NetworkPolicy that admits traffic to identity-service only from this release's own pods (the API gateway and the backends that call identity-service directly) and from `extraIngress`. Turn it on when `identity.trustedProxies` includes the pod network, or any pod can send a false `X-Forwarded-For`. Requires a CNI that enforces NetworkPolicy. |
| identity.networkPolicy.enabled | bool | `false` | Create the NetworkPolicy. Off by default so it cannot cut off clients on clusters you have not checked. |
| identity.networkPolicy.extraIngress | list | `[]` | Extra ingress rules, appended verbatim. Add your metrics scraper, and the ingress controller or Istio ingress gateway when you set `identity.ingress` or `identity.virtualService`. |
| identity.nodeSelector | object | `{}` | Node selector |
| identity.oidc | object | (see fields below) | Optional upstream OIDC configuration. Empty fields add no chart override, preserving configuration supplied through Secrets and application defaults. Nonempty fields emit explicit environment variables and override same-named Secret entries; identity.env takes precedence. Keep client secrets and private keys in identity.secretName or identity.extraEnvSecrets. The chart validates provider and authentication-method names; Identity Service validates provider-specific configuration at startup, including configuration supplied through Secrets. |
| identity.oidc.clientAuthMethod | string | `""` | Client auth method at the IdP token endpoint (validated): `private_key_jwt` (needs `..._OIDC_PRIVATE_KEY` in the Secret), `client_secret_basic`, or `client_secret_post` (both need `..._OIDC_CLIENT_SECRET` in the Secret). |
| identity.oidc.clientId | string | `""` | Client ID registered for identity at the upstream IdP. |
| identity.oidc.defaultTenantId | string | `""` | For `entra`, `okta`, `pingfederate`, `lastwall`, and `google`: not used; each person takes their tenant from their own membership. Otherwise OPTIONAL, and NOT needed for a migration: migrated users carry their tenant on their imported principal, so tenancy resolves without this. It only stamps a fallback grouping for NET-NEW users at a grouping-less IdP (a Keycloak realm) with no principal yet, and only makes sense for a single-tenant deployment (one realm cannot default to the right one of several imported tenants). Set it to the provider tenant id the deployment's tenant mapping is keyed on. |
| identity.oidc.issuer | string | `""` | Upstream IdP issuer URL, no trailing slash. OIDC discovery resolves at this issuer at startup. |
| identity.oidc.provider | string | `""` | Required. The sign-in provider: `local`, `zitadel`, `keycloak`, `entra`, `okta`, `pingfederate`, `lastwall` or `google`; the chart refuses to render with it empty. Zitadel installs set `zitadel`. Select one provider per deployment. Okta, Google, and Lastwall are Preview integrations. With `local` there is no identity provider: people sign in with local accounts that identity-service stores, identity-service ignores the other `identity.oidc` values, and [Installing with no identity provider](#installing-with-no-identity-provider) lists the other keys it requires. Rendered as `ISTARI_DIGITAL_IDENTITY_SERVICE_SIGN_IN_PROVIDER`. |
| identity.oidc.scopes | string | `""` | Space-separated OIDC scopes to request. Empty adds no chart override; Secrets or Identity Service determine the scopes. Use the scopes required by your provider configuration. |
| identity.podAnnotations | object | `{}` | Additional annotations to add to pods |
| identity.podLabels | object | `{}` | Additional labels to add to pods |
| identity.podSecurityContext | object | `{"fsGroup":65532}` | Pod security context |
| identity.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Registry URL for images. The combination of registry, image, and tag will be used to pull the image. |
| identity.replicaCount | int | `1` | Replica count |
| identity.resources | object | `{"limits":{"memory":"2Gi"},"requests":{"cpu":"1","memory":"2Gi"}}` | Set CPU/memory requests; no CPU limit (CFS throttling), memory limit == request. |
| identity.restartPolicy | string | `"Always"` | Restart policy |
| identity.secretName | string | `"istari-identity"` | Secret name. The secret should contain the environment variables required by the service. |
| identity.serviceAccountAnnotations | object | `{}` | Additional annotations to apply to the identity service account and, when the chart generates the first admin's password, to the first-admin hook's service account (`<release>-identity-local-admin-bootstrap`). A cloud identity binding that names a service account must allow both. |
| identity.serviceAnnotations | object | `{}` | Additional annotations to apply to the service, note the following annotations for duplicate keys. |
| identity.serviceType | string | `"ClusterIP"` | Service Type. Available options are ClusterIP, NodePort, LoadBalancer, ExternalName. |
| identity.tag | string | `"2.5.0"` | Image tag. The combination of registry, image, and tag will be used to pull the image. |
| identity.tolerations | list | `[]` | Tolerations. Example:  ``` tolerations: - "effect": "NoSchedule"   "key": "istari.k8s.io/role"   "operator": "Equal"   "value": "main" ``` |
| identity.trustedProxies | list | `[]` | IP addresses or CIDR ranges of the proxies in front of identity-service, such as the API gateway's pods and the ingress controller in front of it. identity-service trusts their `X-Forwarded-For` to find each client's address for its per-address sign-in limit. Required with `identity.oidc.provider: local`; use `127.0.0.1` when clients connect to identity-service directly. Behind an Istio sidecar the list must include `127.0.0.6`, or every client shares one sign-in limit. Left empty, behind the chart's API gateway every client shares one sign-in limit, and with `identity.ingress`, `identity.virtualService` or an Istio sidecar identity-service believes any `X-Forwarded-For` a client sends. See [Client addresses and the sign-in limit](#client-addresses-and-the-sign-in-limit). |
| identity.virtualService.annotations | object | `{}` | Annotations on the VirtualService. |
| identity.virtualService.enabled | bool | `false` | Create an Istio VirtualService for this service. Requires Istio installed in the cluster with the `networking.istio.io/v1` CRD (Istio 1.22+). |
| identity.virtualService.gateways | list | `[]` | `spec.gateways[]` — Gateway resources to attach to. Use `<namespace>/<gateway-name>` to reference a Gateway in another namespace. Leave empty for mesh-internal traffic only. |
| identity.virtualService.hosts | list | `["identity.example.com"]` | `spec.hosts[]` — DNS names this VirtualService matches (FQDNs, or short names for mesh-internal traffic). The default below is an EXAMPLE — you MUST replace it with your actual hostname(s) before enabling the VirtualService. Clearing this list while `enabled: true` will cause the chart to fail to render. |
| identity.virtualService.labels | object | `{}` | Additional labels on the VirtualService (in addition to the standard Identity Service labels). |
| identity.volumeMounts | list | `[]` | Volume Mounts for pod containers |
| identity.volumes | list | `[]` | Pod Volumes |
| imagePullSecrets[0].name | string | `"docker-pull-secret"` |  |
| jaeger.enabled | bool | `false` | Enable / Disable the Jaeger subchart. When `false`, the subchart is not rendered at all and no Jaeger-dependent `OTEL_*` defaults are injected into the OTEL-SDK services (fileservice, identity, mcp, secure-connection). The api-gateway proxy is the exception: with `apiGateway.tracing.enabled: true` it still injects its own `OTEL_SERVICE_NAME`, `OTEL_RESOURCE_ATTRIBUTES`, and `OTEL_EXPORTER_OTLP_PROTOCOL` (e.g. to point at an external collector; the OTLP endpoint is then yours to supply via `apiGateway.env` / a ConfigMap / a Secret). The downward-API building blocks — `POD_NAME`, `POD_NAMESPACE`, `POD_UID`, `CONTAINER_NAME` — are still injected into those services and the api-gateway proxy regardless, so their app code can rely on them. |
| jaeger.fullnameOverride | string | `"jaeger"` | Override the Jaeger resource name prefix. With the default `jaeger`, the in-cluster OTLP endpoints are `http://jaeger:4317` (gRPC) and `http://jaeger:4318` (HTTP). The injected `OTEL_EXPORTER_OTLP_ENDPOINT` values and the post-install notes track this override automatically. |
| jaeger.jaeger.extraEnv | list | `[{"name":"OTEL_TRACES_SAMPLER","value":"always_off"},{"name":"GOMEMLIMIT","valueFrom":{"resourceFieldRef":{"divisor":"1","resource":"limits.memory"}}}]` | Extra env for the Jaeger container. `OTEL_TRACES_SAMPLER=always_off` disables Jaeger's self-tracing — without it, every UI search stores `jaeger` spans alongside real traces; ingestion of application traces is unaffected. Remove that entry if you need Jaeger's internal traces to debug Jaeger itself. `GOMEMLIMIT` tracks the container's memory limit so the Go GC compresses the heap near the cap instead of exiting out-of-memory. NOTE: if you set `extraEnv` in your own values file, it replaces this entire list rather than adding to it (Helm does not merge lists) — copy these default entries into your list unless you intend to remove them. |
| jaeger.jaeger.extraVolumeMounts | list | `[{"mountPath":"/badger","name":"badger-data"}]` | Mounts the Badger storage volume at the path referenced by `jaeger.userconfig`. |
| jaeger.jaeger.extraVolumes | list | `[{"name":"badger-data","persistentVolumeClaim":{"claimName":"jaeger-badger"}}]` | Volumes for the Badger storage directories. References the `jaeger-badger` PVC created by this chart when `jaeger.persistence.enabled` is true — keep the claim name in sync if you change `jaeger.persistence`. |
| jaeger.jaeger.image.pullSecrets | list | `["docker-pull-secret"]` | Image pull secret names applied to the Jaeger Pod. The umbrella chart's top-level `imagePullSecrets` does not propagate to subcharts, so this is set explicitly. Defaults to `docker-pull-secret` to match the rest of the istari-platform chart. |
| jaeger.jaeger.image.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Jaeger image registry. Defaults to the Istari customer-docker JFrog repo. |
| jaeger.jaeger.image.repository | string | `"istaridigital.com/jaeger-fips"` | Jaeger image repository. Defaults to the Chainguard FIPS Jaeger (v2) image. |
| jaeger.jaeger.image.tag | string | `"2.22.0"` | Jaeger image tag. |
| jaeger.jaeger.livenessProbe | object | `{"failureThreshold":5,"httpGet":{"path":"/status","port":13133,"scheme":"HTTP"},"initialDelaySeconds":5,"periodSeconds":15,"successThreshold":1,"timeoutSeconds":5}` | Liveness probe for the Jaeger container, hitting the healthcheckv2 `/status` endpoint. `timeoutSeconds` is 5 (not the subchart default 1): a Badger compaction pause can stall `/status` past a 1s deadline and, after five misses, kill an otherwise-healthy Pod. The startup probe above covers the boot window. |
| jaeger.jaeger.readinessProbe | object | `{"failureThreshold":3,"httpGet":{"path":"/status","port":13133,"scheme":"HTTP"},"initialDelaySeconds":1,"periodSeconds":10,"successThreshold":1,"timeoutSeconds":5}` | Readiness probe for the Jaeger container, hitting the healthcheckv2 `/status` endpoint. `timeoutSeconds` raised to 5 to match the liveness probe. |
| jaeger.jaeger.resources | object | `{"limits":{"memory":"16Gi"},"requests":{"cpu":"250m","memory":"2Gi"}}` | Resources for the Jaeger container. Badger's memory scales with the stored dataset (heap indexes/bloom filters plus memory-mapped data files), and compaction transiently spikes RSS above steady state with no knob to cap it — so size the memory limit for the spike, not the average, or a healthy Pod is OOM-killed mid-compaction and crash-loops. `GOMEMLIMIT` (in `extraEnv`) tracks the limit so the GC compacts near the cap, but cannot absorb a spike past it. The request is a modest floor (the Pod bursts to the limit); the limit reserves nothing until used, so it carries the headroom. Raise both alongside `jaeger.persistence.size` / `ttl.spans` for heavier ingest. |
| jaeger.jaeger.securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"runAsNonRoot":true}` | Container `securityContext` for the Jaeger container, matching the hardening applied to the rest of the istari-platform chart. The subchart's default Pod-level securityContext (uid/gid/fsGroup 10001) is kept so the Badger PVC is writable by the non-root user. |
| jaeger.jaeger.startupProbe | object | `{"failureThreshold":120,"httpGet":{"path":"/status","port":13133,"scheme":"HTTP"},"initialDelaySeconds":10,"periodSeconds":10,"successThreshold":1,"timeoutSeconds":5}` | Startup probe for the Jaeger container, holding liveness off until the Jaeger v2 healthcheckv2 endpoint (`/status` on 13133, enabled by `userconfig`) first reports healthy. Cold-start grows with store size in two phases — Badger opening every on-disk table, then the collector populating its block cache and service/operation index — both of which must finish before `/status` is healthy; without this probe the liveness probe SIGTERMs the container mid-boot and crash-loops it (common after a reschedule, when the single-replica Pod re-opens the whole store). Budget is `failureThreshold` × `periodSeconds` (default ~20 min); it only delays detecting a failed boot, so scale `failureThreshold` up alongside `jaeger.persistence.size`. Give a waited or atomic `helm upgrade` a deploy timeout above this budget plus scheduling time; past it, a wait-only upgrade is marked failed with resources left in place, while an atomic one also rolls back mid-boot. |
| jaeger.persistence.annotations | object | `{}` | Additional annotations for the Badger PVC. |
| jaeger.persistence.enabled | bool | `true` | Create a PersistentVolumeClaim named `jaeger-badger` for Badger trace storage. The PVC is deleted on `helm uninstall` (trace history is disposable). Note: block-storage PVCs are zonal on AWS/Azure — the Jaeger Pod becomes pinned to the volume's availability zone (on Azure, a ZRS storage class avoids this). Disable only if you also switch `jaeger.userconfig` to in-memory storage and set `jaeger.jaeger.extraVolumes` / `jaeger.jaeger.extraVolumeMounts` to `[]` (see the `jaeger.userconfig` comment for the full recipe; the chart refuses to render a half-configured state). |
| jaeger.persistence.size | string | `"100Gi"` | Size of the Badger PVC. Retention is TIME-based only (`ttl.spans` in `jaeger.userconfig`, default 72h): Badger does not evict under disk pressure, so a full volume stops ingestion and wedges GC (which itself needs free disk to reclaim), crash-looping the Pod — size with headroom. The default holds a moderate store; for a short-lived Jaeger, prefer in-memory storage (see `jaeger.userconfig`) over a tiny PVC. Fill rate ≈ 20Gi per 72h (~80 KB/s of spans); expired data is reclaimed lazily. Alert on `kubelet_volume_stats_used_bytes` near 80%. Raising this expands the volume in place when the StorageClass allows. Disk is usually not the first limit — compaction memory (`jaeger.jaeger.resources`) and cold-start time (`jaeger.jaeger.startupProbe`) grow with store size too; cap all three via `ttl.spans` or sampling (see `jaeger.userconfig`). Recovery from a wedged store: scale Jaeger down, delete the PVC, wait for it to be gone, then `helm upgrade` (or re-sync) to recreate an empty claim before Jaeger restarts — this discards trace history. Upgrade note: raising this value resizes the bound PVC, which FAILS the `helm upgrade` on a StorageClass without `allowVolumeExpansion` — an existing release on non-expandable storage must pin its current `size` here (or migrate to an expandable class) before upgrading. And never lower `size` below the current PVC — Kubernetes rejects a shrink, so a rollback to a smaller value fails too. |
| jaeger.persistence.storageClassName | string | `""` | StorageClass for the Badger PVC. Empty string uses the cluster's default StorageClass. |
| jaeger.userconfig | object | `{"exporters":{"jaeger_storage_exporter":{"trace_storage":"primary_store"}},"extensions":{"healthcheckv2":{"http":{"endpoint":"0.0.0.0:13133"},"use_v2":true},"jaeger_query":{"storage":{"traces":"primary_store"}},"jaeger_storage":{"backends":{"primary_store":{"badger":{"directories":{"keys":"/badger/keys","values":"/badger/values"},"ephemeral":false,"ttl":{"spans":"72h"}}}}}},"processors":{"batch":{}},"receivers":{"otlp":{"protocols":{"grpc":{"endpoint":"0.0.0.0:4317"},"http":{"endpoint":"0.0.0.0:4318"}}}},"service":{"extensions":["jaeger_storage","jaeger_query","healthcheckv2"],"pipelines":{"traces":{"exporters":["jaeger_storage_exporter"],"processors":["batch"],"receivers":["otlp"]}}}}` | Jaeger v2 configuration (passed to the binary via `--config`). REQUIRED: without a config file Jaeger v2 binds OTLP to localhost only (unreachable from other Pods) and serves no health endpoint on port 13133, so the subchart's probes would crash-loop the Pod. This default enables OTLP gRPC/HTTP ingest on all interfaces, the query UI, and Badger storage with a 72h span TTL. To use ephemeral in-memory storage instead: replace the `badger:` block with `memory: {max_traces: 100000}`, set `jaeger.jaeger.extraVolumes`/`extraVolumeMounts` to `[]`, and set `jaeger.persistence.enabled: false`. Store size ≈ ingest-rate × `ttl.spans`, and compaction memory and cold-start time scale with it; at high volume, cap all three via `ttl.spans` and/or a `tail_sampling` processor (commented example in `processors` below). |
| mcp.affinity | object | `{}` | Affinity |
| mcp.autoscaling.cpuUtilization | int | `80` | Average CPU utilization percentage. Set to `null` to disable. |
| mcp.autoscaling.enabled | bool | `false` | Enable/Disable autoscaling |
| mcp.autoscaling.maxReplicas | int | `3` | Maximum number of replicas |
| mcp.autoscaling.memoryUtilization | int | `80` | Average Memory utilization percentage. Set to `null` to disable. |
| mcp.autoscaling.minReplicas | int | `1` | Minimum number of replicas |
| mcp.commonLabels | object | `{}` | Additional labels to add to all of this service's resources |
| mcp.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":false,"runAsNonRoot":true,"runAsUser":65532}` | Primary container's security context |
| mcp.deploymentAnnotations | object | `{}` | Additional annotations to add to the deployment |
| mcp.enabled | bool | `false` | Enable / Disable the whole deployment |
| mcp.env | list | `[]` |  |
| mcp.extraEnvConfigMaps | list | `[]` | Extra ConfigMaps whose entries become environment variables (listed in `envFrom` after any chart-injected defaults and before the user-specified Secrets, so those Secrets win on duplicate keys). |
| mcp.extraEnvSecrets | list | `[]` | Extra secrets to mount in the pod. The secrets should contain the environment variables required by the service. |
| mcp.image | string | `"mcp-service"` | Image name. The combination of registry, image, and tag will be used to pull the image. |
| mcp.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy |
| mcp.ingress.annotations | object | `{}` | Annotations on the Ingress. Use this for controller-specific behavior (cert-manager, nginx, ALB, etc.). |
| mcp.ingress.className | string | `""` | `ingressClassName` on the Ingress. Leave empty to use the cluster's default IngressClass. |
| mcp.ingress.enabled | bool | `false` | Create a Kubernetes Ingress for this service. The cluster must have an Ingress controller (nginx, ALB / EKS Auto Mode, GCE, Traefik, etc.) that watches the chosen IngressClass. |
| mcp.ingress.hosts | list | `[{"host":"mcp.istari.customer-domain.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | One entry per `spec.rules[]`. `host` is optional — when omitted, the rule matches any host. |
| mcp.ingress.labels | object | `{}` | Additional labels on the Ingress (in addition to the standard mcp labels). |
| mcp.ingress.servicePort | int | `80` | Service port the Ingress targets. Defaults to 80. |
| mcp.ingress.tls | list | `[]` | TLS configuration; passed through to `spec.tls[]` verbatim. |
| mcp.nodeSelector | object | `{}` | Node selector |
| mcp.podAnnotations | object | `{}` | Additional annotations to add to pods |
| mcp.podLabels | object | `{}` | Additional labels to add to pods |
| mcp.podSecurityContext | object | `{"fsGroup":65532}` | Pod security context |
| mcp.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Registry URL for images. The combination of registry, image, and tag will be used to pull the image. |
| mcp.replicaCount | int | `1` | Replica count |
| mcp.resources | object | `{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"1Gi"}}` | Set CPU/memory requests; no CPU limit (CFS throttling), memory limit == request. |
| mcp.restartPolicy | string | `"Always"` | Restart policy |
| mcp.secretName | string | `"istari-mcp"` | Secret name. The secret should contain the environment variables required by the service. Note that a ConfigMap is also automatically created & used with the correct value for ISTARI_DIGITAL_REGISTRY_SERVICE_URL |
| mcp.serviceAccountAnnotations | object | `{}` | Additional annotations to apply to the service account |
| mcp.serviceAnnotations | object | `{}` | Additional annotations to apply to the service, note the following annotations for duplicate keys. |
| mcp.serviceType | string | `"ClusterIP"` | Service Type. Available options are ClusterIP, NodePort, LoadBalancer, ExternalName. |
| mcp.tag | string | `"0.10.0"` | Image tag. The combination of registry, image, and tag will be used to pull the image. |
| mcp.tolerations | list | `[]` | Tolerations. Example:  ``` tolerations: - "effect": "NoSchedule"   "key": "istari.k8s.io/role"   "operator": "Equal"   "value": "main" ``` |
| mcp.virtualService.annotations | object | `{}` | Annotations on the VirtualService. |
| mcp.virtualService.enabled | bool | `false` | Create an Istio VirtualService for this service. Requires Istio installed in the cluster with the `networking.istio.io/v1` CRD (Istio 1.22+). |
| mcp.virtualService.gateways | list | `[]` | `spec.gateways[]` — Gateway resources to attach to. Use `<namespace>/<gateway-name>` to reference a Gateway in another namespace. Leave empty for mesh-internal traffic only. |
| mcp.virtualService.hosts | list | `["mcp.example.com"]` | `spec.hosts[]` — DNS names this VirtualService matches (FQDNs, or short names for mesh-internal traffic). The default below is an EXAMPLE — you MUST replace it with your actual hostname(s) before enabling the VirtualService. Clearing this list while `enabled: true` will cause the chart to fail to render. |
| mcp.virtualService.labels | object | `{}` | Additional labels on the VirtualService (in addition to the standard mcp labels). |
| mcp.volumeMounts | list | `[]` | Volume Mounts for pod containers |
| mcp.volumes | list | `[]` | Pod Volumes |
| nameOverride | string | `""` | Override the value used for the label 'app.kubernetes.io/name', which defaults to the chart name (istari-platform). |
| nats.config.cluster.enabled | bool | `true` | Enable NATS clustering for HA. Defaults to `true` to match the production deployment pattern. |
| nats.config.jetstream.enabled | bool | `true` | Enable JetStream (NATS persistence layer). Required by fileservice. |
| nats.config.jetstream.fileStore.pvc.storageClassName | string/null | `null` (the cluster's default StorageClass) | StorageClass for JetStream's PersistentVolumeClaim. Left unset so the claim uses the cluster's default StorageClass; set it to bind to a specific one. A cluster with no default StorageClass and no value here leaves the claim `Pending` and NATS never starts. |
| nats.config.merge.authorization.token | string | `"<< $NATS_AUTH_TOKEN >>"` | NATS auth token. The `<< $NATS_AUTH_TOKEN >>` placeholder is substituted at startup with the value of the `NATS_AUTH_TOKEN` env var (set below from your Kubernetes Secret). |
| nats.container.env | object | `{"NATS_AUTH_TOKEN":{"valueFrom":{"secretKeyRef":{"key":"NATS_AUTH_TOKEN","name":"istari-nats"}}}}` | Container env. The `NATS_AUTH_TOKEN` value is wired to the user-managed Secret (default: `istari-nats` / key `NATS_AUTH_TOKEN`). Override `secretKeyRef.name` and `secretKeyRef.key` if your Secret uses a different name or key. |
| nats.container.image.repository | string | `"istaridigital.jfrog.io/customer-docker/istaridigital.com/nats-fips"` | NATS server image repository. Defaults to the Chainguard FIPS variant in the Istari customer-docker JFrog repo. |
| nats.container.image.tag | string | `"2.15.1"` | NATS server image tag. |
| nats.enabled | bool | `true` | Enable / Disable the bundled NATS subchart. Enabled by default, since the fileservice (registry-service) requires NATS. Set to `false` only if you run your own NATS: the subchart is then not rendered at all and no NATS env vars are injected into fileservice, leaving you to point the registry service at your own instance via `fileservice.env` (or one of its ConfigMaps / Secrets). |
| nats.fullnameOverride | string | `"nats"` | Override the NATS resource name prefix. With the default `nats`, the in-cluster Service is reachable at `nats://nats:4222` (the URL this chart injects as `FILE_SERVICE_NATS_URL`). Change this only if you also override `fileservice.env` with a matching URL. |
| nats.global.image.pullSecretNames | list | `["docker-pull-secret"]` | Image pull secret names applied to every Pod created by the NATS subchart. The umbrella chart's top-level `imagePullSecrets` does not propagate to subcharts, so this is set explicitly. Defaults to `docker-pull-secret` to match the rest of the istari-platform chart. |
| nats.natsBox.container.image.repository | string | `"istaridigital.jfrog.io/customer-docker/istaridigital.com/nats-box-fips"` | nats-box image repository. Defaults to the Chainguard FIPS variant. |
| nats.natsBox.container.image.tag | string | `"0.20.0"` | nats-box image tag. |
| nats.natsBox.enabled | bool | `true` | Deploy the `nats-box` utility container (lightweight client for debugging from inside the cluster). |
| nats.podTemplate.merge.spec.securityContext | object | `{"fsGroup":65532}` | `securityContext` applied to NATS Pods. `fsGroup: 65532` matches the rest of the chart so JetStream PVCs are writable by the non-root NATS user. |
| nats.promExporter.enabled | bool | `false` | Deploy the NATS Prometheus exporter sidecar. Enable when scraping NATS metrics via a PodMonitor/ServiceMonitor. |
| nats.promExporter.image.repository | string | `"istaridigital.jfrog.io/customer-docker/istaridigital.com/prometheus-nats-exporter-fips"` | Prometheus exporter image repository. Defaults to the Chainguard FIPS variant. |
| nats.promExporter.image.tag | string | `"0.20.2"` | Prometheus exporter image tag. |
| nats.reloader.enabled | bool | `true` | Deploy the NATS config-reloader sidecar (recommended). Reloads NATS config on ConfigMap changes without restarting the StatefulSet. |
| nats.reloader.image.repository | string | `"istaridigital.jfrog.io/customer-docker/istaridigital.com/nats-server-config-reloader-fips"` | Config-reloader image repository. Defaults to the Chainguard FIPS variant. |
| nats.reloader.image.tag | string | `"0.24.0"` | Config-reloader image tag. |
| nats.statefulSet.merge.spec.persistentVolumeClaimRetentionPolicy | object | `{"whenDeleted":"Delete","whenScaled":"Delete"}` | Delete the JetStream PVCs when the StatefulSet is deleted or scaled down. Set to `Retain` if you need the data to outlive the StatefulSet. |
| provisioner | object | (see fields below) | Settings for the provisioner: a one-shot Terraform-in-a-Job (an ordinary release resource, not a Helm hook) that generates and publishes platform secrets. Its current use is registering the registry/frontend/mcp services as OAuth/OIDC clients — generating their credentials for identity to read at startup — and it may grow to other secret-generation uses. Not for secure-connection-service (see `identity.agentRegistration`). |
| provisioner.activeDeadlineSeconds | int | `180` | `spec.activeDeadlineSeconds` for the provisioning Job — a wall-clock ceiling after which a stuck or failing Job goes `Failed`, surfacing the error instead of leaving consumer pods waiting on a Secret that never arrives. The Terraform run normally completes in seconds. |
| provisioner.affinity | object | `{}` | Affinity for the provisioning Job pod. |
| provisioner.backend | object | (see fields below) | Terraform state backend: a Kubernetes Secret (with Lease-based locking), needing no external cloud state infra. |
| provisioner.backend.secretSuffix | string | derived from `provisioner.fullname`, e.g. `istari-provisioner-terraform-state` | Suffix for the state Secret's name — the Secret (and its Lease lock) is named `tfstate-<workspace>-<secretSuffix>` / `lock-tfstate-<workspace>-<secretSuffix>`. Empty derives the suffix from `provisioner.fullname` (`<fullnameOverride>-provisioner`, or `<release>-provisioner` when `fullnameOverride` is unset). Because `fullnameOverride` defaults to `istari`, two releases in one namespace share state unless given distinct `fullnameOverride` values (or a distinct `secretSuffix` here). Must not end with `-<number>` — the backend reserves that suffix shape for its own state-chunking index, and a value ending that way is rejected at render time. |
| provisioner.backoffLimit | int | `6` | `spec.backoffLimit` for the provisioning Job. |
| provisioner.commonLabels | object | `{}` | Additional labels to add to all of this component's resources |
| provisioner.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":false,"runAsNonRoot":true,"runAsUser":65532}` | Provisioner container's security context. |
| provisioner.enabled | bool | `true` | Enable / Disable the whole provisioner release. |
| provisioner.env | list | `[]` | Extra environment variables for the provisioner container. |
| provisioner.external | bool | `false` | Set when the provisioner runs in a separate release: this release then mounts the Secrets of its enabled clients but does not run the provisioner. Not needed when `enabled` is true. |
| provisioner.extraEnvSecrets | list | `[]` | Extra secrets to mount (via `envFrom`) into the provisioner container. |
| provisioner.image | string | `"provisioner"` | Image name. |
| provisioner.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy. |
| provisioner.imagePullSecrets | list | `[]` | Image pull secrets for the provisioning Job pod. When empty, the chart-wide `imagePullSecrets` apply. |
| provisioner.nodeSelector | object | `{}` | Node selector for the provisioning Job pod. |
| provisioner.planOnly | bool | `false` | When true, run `terraform plan` only (no `apply`). |
| provisioner.podAnnotations | object | `{}` | Annotations for the provisioning Job Pod template only — the chart defaults `sidecar.istio.io/inject: "false"` here so these one-shot Job pods do not get a (never-exiting) Istio sidecar; your entries merge over that default, so set it to `"true"` to re-enable injection. |
| provisioner.podSecurityContext | object | `{"fsGroup":65532}` | Pod security context. The image runs as nonroot (uid 65532) — fsGroup is required so the terraform-work emptyDir it writes `.terraform/` into is group-writable by that user. |
| provisioner.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Registry URL for the provisioner's image. |
| provisioner.rerunToken | string | `""` | Change this to any new value to force the provisioning Job to rerun without changing any other input: `helm upgrade --reuse-values --set provisioner.rerunToken=<anything>`. The Job's name is a hash of its inputs, and this token is one of them. |
| provisioner.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"1","memory":"512Mi"}}` | Resource requests/limits for the provisioner Job. |
| provisioner.secretRotationIteration | int | `1` | Increase by one to replace the credentials the provisioner generates, then restart the identity service, the registry service and MCP. See [Rotating the generated secrets](#rotating-the-generated-secrets). |
| provisioner.secretValuePrefix | string | `"istsec_"` | Prefix for generated secrets that are free-form strings (the MCP client secret), so log masking and code scanning can recognise them. Empty for none. After changing it, restart MCP once the provisioner Job has completed. |
| provisioner.serviceAccountAnnotations | object | `{}` | Annotations on the provisioner ServiceAccount — e.g. for a pod-identity annotation. |
| provisioner.tag | string | `"0.6.1"` | Image tag. |
| provisioner.tolerations | list | `[]` | Tolerations for the provisioning Job pod. |
| secureConnection.affinity | object | `{}` | Affinity |
| secureConnection.autoscaling.cpuUtilization | int | `80` | Average CPU utilization percentage. Set to `null` to disable. |
| secureConnection.autoscaling.enabled | bool | `false` | Enable/Disable autoscaling |
| secureConnection.autoscaling.maxReplicas | int | `2` | Maximum number of replicas |
| secureConnection.autoscaling.memoryUtilization | int | `80` | Average Memory utilization percentage. Set to `null` to disable. |
| secureConnection.autoscaling.minReplicas | int | `1` | Minimum number of replicas |
| secureConnection.commonLabels | object | `{}` | Additional labels to add to all of this service's resources |
| secureConnection.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":false,"runAsNonRoot":true,"runAsUser":65532}` | Primary container's security context |
| secureConnection.deploymentAnnotations | object | `{}` | Additional annotations to add to the deployment |
| secureConnection.enabled | bool | `false` | Enable / Disable the whole deployment |
| secureConnection.env | list | `[]` |  |
| secureConnection.extraEnvConfigMaps | list | `[]` | Extra ConfigMaps whose entries become environment variables (listed in `envFrom` after any chart-injected defaults and before the user-specified Secrets, so those Secrets win on duplicate keys). |
| secureConnection.extraEnvSecrets | list | `[]` | Extra secrets to mount in the pod. The secrets should contain the environment variables required by the service. |
| secureConnection.image | string | `"secure-connection-service"` | Image name. The combination of registry, image, and tag will be used to pull the image. |
| secureConnection.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy |
| secureConnection.ingress.annotations | object | `{}` | Annotations on the Ingress. Use this for controller-specific behavior (cert-manager, nginx, ALB, etc.). |
| secureConnection.ingress.className | string | `""` | `ingressClassName` on the Ingress. Leave empty to use the cluster's default IngressClass. |
| secureConnection.ingress.enabled | bool | `false` | Create a Kubernetes Ingress for this service. The cluster must have an Ingress controller (nginx, ALB / EKS Auto Mode, GCE, Traefik, etc.) that watches the chosen IngressClass. |
| secureConnection.ingress.hosts | list | `[{"host":"secure-connection.istari.customer-domain.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | One entry per `spec.rules[]`. `host` is optional — when omitted, the rule matches any host. |
| secureConnection.ingress.labels | object | `{}` | Additional labels on the Ingress (in addition to the standard secure-connection labels). |
| secureConnection.ingress.servicePort | int | `80` | Service port the Ingress targets. Defaults to 80. |
| secureConnection.ingress.tls | list | `[]` | TLS configuration; passed through to `spec.tls[]` verbatim. |
| secureConnection.migrations.autoCleanupSuccessfulJob | bool | `true` | Automatically clean up the successful migration hook `Job` by including **`hook-succeeded`** in `helm.sh/hook-delete-policy` (alongside `before-hook-creation`). When `true`, Helm may remove the Job after the migration succeeds (less clutter; logs are shorter-lived on the cluster). When `false`, only `before-hook-creation` is set, so the completed Job (and its Pods) remain until the next install or upgrade replaces the hook—useful for auditing or inspecting migration logs. |
| secureConnection.migrations.backoffLimit | int | `0` | `spec.backoffLimit` for the migration `Job` (number of retries after a failed Pod). `0` means no retries. |
| secureConnection.migrations.env | list | `[]` | Extra environment variables for the migration workloads only (the `db-migrate` Job, or the `init-db` init container when `runAsJob` is `false`), rendered after the service-level `env` — on duplicate names, these win. |
| secureConnection.migrations.podAnnotations | object | `{}` | Annotations for the migration Job Pod template only — the chart defaults `sidecar.istio.io/inject: "false"` here so these one-shot Job pods do not get a (never-exiting) Istio sidecar; your entries merge over that default, so set it to `"true"` to re-enable injection. |
| secureConnection.migrations.podLabels | object | `{}` | Extra labels for the migration Job Pod template only (in addition to the standard secure-connection labels). |
| secureConnection.migrations.runAsJob | bool | `false` | Run Alembic database migrations as a Helm `pre-install` / `pre-upgrade` Job instead of a Deployment `initContainer`. When `true`, a `Job` runs `alembic upgrade head` once per release before the secure-connection Deployment rolls out; the secure-connection `ServiceAccount` and env `ConfigMap` are annotated with the same hooks so they exist before the Job runs. When `false`, migrations run in an `initContainer` on each secure-connection Pod before the main container starts (legacy behavior). |
| secureConnection.nodeSelector | object | `{}` | Node selector |
| secureConnection.podAnnotations | object | `{}` | Additional annotations to add to pods |
| secureConnection.podLabels | object | `{}` | Additional labels to add to pods |
| secureConnection.podSecurityContext | object | `{"fsGroup":65532}` | Pod security context |
| secureConnection.registry | string | `"istaridigital.jfrog.io/customer-docker"` | Registry URL for images. The combination of registry, image, and tag will be used to pull the image. |
| secureConnection.replicaCount | int | `1` | Replica count |
| secureConnection.resources | object | `{"limits":{"memory":"8Gi"},"requests":{"cpu":"3","memory":"8Gi"}}` | Set CPU/memory requests; no CPU limit (CFS throttling), memory limit == request. |
| secureConnection.restartPolicy | string | `"Always"` | Restart policy |
| secureConnection.secretName | string | `"istari-secure-connection"` | Secret name. The secret should contain the environment variables required by the service. |
| secureConnection.serviceAccountAnnotations | object | `{}` | Additional annotations to apply to the service account |
| secureConnection.serviceAnnotations | object | `{}` | Additional annotations to apply to the service, note the following annotations for duplicate keys. |
| secureConnection.serviceType | string | `"ClusterIP"` | Service Type. Available options are ClusterIP, NodePort, LoadBalancer, ExternalName. |
| secureConnection.tag | string | `"12.0.1"` | Image tag. The combination of registry, image, and tag will be used to pull the image. |
| secureConnection.tolerations | list | `[]` | Tolerations. Example:  ``` tolerations: - "effect": "NoSchedule"   "key": "istari.k8s.io/role"   "operator": "Equal"   "value": "main" ``` |
| secureConnection.virtualService.annotations | object | `{}` | Annotations on the VirtualService. |
| secureConnection.virtualService.enabled | bool | `false` | Create an Istio VirtualService for this service. Requires Istio installed in the cluster with the `networking.istio.io/v1` CRD (Istio 1.22+). |
| secureConnection.virtualService.gateways | list | `[]` | `spec.gateways[]` — Gateway resources to attach to. Use `<namespace>/<gateway-name>` to reference a Gateway in another namespace. Leave empty for mesh-internal traffic only. |
| secureConnection.virtualService.hosts | list | `["secure-connection.example.com"]` | `spec.hosts[]` — DNS names this VirtualService matches (FQDNs, or short names for mesh-internal traffic). The default below is an EXAMPLE — you MUST replace it with your actual hostname(s) before enabling the VirtualService. Clearing this list while `enabled: true` will cause the chart to fail to render. |
| secureConnection.virtualService.labels | object | `{}` | Additional labels on the VirtualService (in addition to the standard secure-connection labels). |
| secureConnection.volumeMounts | list | `[]` | Volume Mounts for pod containers |
| secureConnection.volumes | list | `[]` | Pod Volumes |
| trustedCertBundle | string | `""` | Optional: Trusted certificate bundle for when using a self-signed certificate. This is a PEM-encoded certificate bundle. AWS, Azure, and GCP root certs will also automatically be trusted. |

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| Istari Digital Infrastructure Team | <infra@istaridigital.com> |  |

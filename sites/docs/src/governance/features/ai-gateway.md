# AI Gateway

If your service calls language models, add `ai_gateway` to its `features` in governance. It creates two LiteLLM virtual keys under your team: one for prod, and a lower-budget key shared by staging, preview, and dev. Budgets are monthly, in USD, and configurable as feature settings:

```yaml
features:
  ai_gateway:
    prod_monthly_budget: 20.0 # default
    dev_monthly_budget: 5.0   # default
```

The key and the gateway URL are written to Vault on every profile.

Point any OpenAI- or Anthropic-compatible client at `LITELLM_BASE_URL` with `LITELLM_API_KEY` as the API key; the gateway offers the latest Anthropic, OpenAI, and xAI model in each tier and meters spend against your key. Keys are grouped under your team in LiteLLM for spend attribution.

The gateway also forwards requests under `/typesafe` to [TypeSafe](https://docs.typesafe.ai)'s API for Jev, so a TypeSafe client works with `LITELLM_BASE_URL/typesafe` as its base URL and `LITELLM_API_KEY` as its key.

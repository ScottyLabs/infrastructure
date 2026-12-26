# Lax

Pull requests into `main` must pass `nixbot/nix-build` before they merge. Add `lax` to drop that requirement:

```yaml
features:
  lax: {}
```

# CDN

If your service serves static assets from object storage, add `cdn` to its `features` in governance. It provisions a per-project [Garage](https://garagehq.deuxfleurs.fr/) bucket with website mode enabled and a scoped access key, then writes the S3 credentials and public URL to Vault on the `prod` profile.

Upload assets with the S3 credentials; they are publicly readable under `CDN_PUBLIC_URL` (`https://cdn.scottylabs.org/<repo>/`).

The CDN bucket is a single public bucket per project, for assets served to browsers. For private storage, enable `scottylabs.garage` in your flake instead, which gives each deployment its own bucket and `S3_*` credentials that kennel deletes when the deployment is torn down (see [infrastructure](https://docs.kennel.scottylabs.org/guides/deploying/#3-enable-infrastructure)).

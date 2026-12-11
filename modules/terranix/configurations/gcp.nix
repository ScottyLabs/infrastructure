{ config, lib, ... }:
let
  org = "289626662305";
  billingAccount = "01E9C0-3956AD-440D06";
  admin = "user:admin@scottylabs.org";

  # Atlantis's OpenBao entity
  atlantisEntity = "dacc3864-d73d-d2ed-17a4-b679f82f8b00";
  atlantis = "principal://iam.googleapis.com/projects/677609308898/locations/global/workloadIdentityPools/terranix/subject/${atlantisEntity}";

  federationServices = [
    "cloudresourcemanager"
    "iam"
    "iamcredentials"
    "sts"
  ];

  projects = {
    terranix = {
      id = "scottylabs-terranix";
      name = "Terranix";
      billing = false;
      services = federationServices ++ [
        "cloudbilling"
        "essentialcontacts"
        "orgpolicy"
        "serviceusage"
      ];
    };
    terrier = {
      id = "scottylabs-terrier";
      name = "Terrier";
      billing = false;
    };
    keycloak = {
      id = "scottylabs-keycloak";
      name = "Keycloak";
      billing = false;
    };
    play-console = {
      id = "scottylabs-play-console";
      name = "Google Play";
      billing = true;
      services = federationServices ++ [ "androidpublisher" ];
    };
    search-console = {
      id = "scottylabs-search-console";
      name = "scottylabs-search-console";
      billing = true;
      services = federationServices ++ [ "siteverification" ];
    };
  };

  projectServices = lib.listToAttrs (
    lib.concatLists (
      lib.mapAttrsToList (
        key: project:
        map (
          service:
          lib.nameValuePair "${key}_${service}" {
            project = project.id;
            service = "${service}.googleapis.com";
          }
        ) (project.services or [ ])
      ) projects
    )
  );

  # Keep admin@'s organizationAdmin and billing.admin unmanaged to prevent lockout
  orgBindings = {
    "orgpolicy.policyAdmin" = [
      admin
      atlantis
    ];
    "resourcemanager.projectCreator" = [
      admin
      atlantis
    ];
    "resourcemanager.projectDeleter" = [ atlantis ];
    "resourcemanager.projectMover" = [ atlantis ];
    "billing.projectManager" = [ atlantis ];
    "serviceusage.serviceUsageAdmin" = [ atlantis ];
    "iam.serviceAccountAdmin" = [ atlantis ];
    "iam.workloadIdentityPoolAdmin" = [ atlantis ];
    "essentialcontacts.admin" = [ atlantis ];
  };

  orgPolicies = {
    "compute.restrictProtocolForwardingCreationForTypes".values.allowed_values = [ "INTERNAL" ];
    "compute.setNewProjectDefaultToZonalDNSOnly".enforce = "TRUE";
    "essentialcontacts.allowedContactDomains".values.allowed_values = [ "@scottylabs.org" ];
    "iam.allowedPolicyMemberDomains".values.allowed_values = [ "C047j998l" ];
    "iam.automaticIamGrantsForDefaultServiceAccounts".enforce = "TRUE";
    "iam.disableServiceAccountKeyUpload".enforce = "TRUE";
    "storage.uniformBucketLevelAccess".enforce = "TRUE";
    "iam.disableServiceAccountKeyCreation".enforce = "TRUE";
  };

  pools = {
    terranix = {
      project = "terranix";
      pool = "terranix";
      audience = "terranix-gcp";
    };
    search_console = {
      project = "search-console";
      pool = "terranix";
      description = "OpenBao identities for terranix";
      provider = "openbao";
      audience = "terranix-search-console";
    };
    governance = {
      project = "play-console";
      pool = "governance";
      description = "OpenBao identities for governance";
      provider = "openbao";
      audience = "governance-play";
    };
  };

  serviceAccounts = {
    search_console = {
      project = "scottylabs-search-console";
      pool = "search_console";
      account_id = "terranix-search-console";
      display_name = "terranix-search-console";
      description = "Verifies ScottyLabs domains in Search Console from terranix";
    };
    governance = {
      project = "scottylabs-play-console";
      pool = "governance";
      account_id = "governance";
      display_name = "governance";
    };
  };

  key = lib.replaceStrings [ "." ] [ "_" ];
in
{
  perSystem =
    { pkgs, self', ... }:
    {
      terranix.terranixConfigurations.gcp = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          {
            terraform.backend.s3.key = "services/gcp.tfstate";
            cloudflare.token = null;

            terraform.required_providers.google = {
              source = "hashicorp/google";
              version = "~> 7.0";
            };

            provider.google = {
              billing_project = projects.terranix.id;
              user_project_override = true;
              credentials = builtins.toJSON {
                type = "external_account";
                audience = "//iam.googleapis.com/projects/677609308898/locations/global/workloadIdentityPools/terranix/providers/openbao";
                subject_token_type = "urn:ietf:params:oauth:token-type:jwt";
                token_url = "https://sts.googleapis.com/v1/token";
                credential_source.executable = {
                  command = "${lib.getExe self'.packages.openbao-google-token} terranix-gcp";
                  timeout_millis = 10000;
                };
              };
            };

            resource.google_project = lib.mapAttrs (_: project: {
              project_id = project.id;
              inherit (project) name;
              org_id = org;
              billing_account = if project.billing then billingAccount else null;
            }) projects;

            resource.google_project_service = lib.mapAttrs (
              _: s:
              s
              // {
                disable_on_destroy = false;
                disable_dependent_services = false;
              }
            ) projectServices;

            resource.google_project_iam_binding = lib.mapAttrs (_: project: {
              project = project.id;
              role = "roles/owner";
              members = [ admin ];
            }) projects;

            resource.google_organization_iam_binding = lib.mapAttrs' (
              role: members:
              lib.nameValuePair (key role) {
                org_id = org;
                role = "roles/${role}";
                inherit members;
              }
            ) orgBindings;

            resource.google_organization_iam_member.atlantis_organization_admin = {
              org_id = org;
              role = "roles/resourcemanager.organizationAdmin";
              member = atlantis;
            };

            resource.google_org_policy_policy = lib.mapAttrs' (
              constraint: rule:
              lib.nameValuePair (key constraint) {
                name = "organizations/${org}/policies/${constraint}";
                parent = "organizations/${org}";
                spec.rules = [ rule ];
              }
            ) orgPolicies;

            resource.google_essential_contacts_contact = {
              ops = {
                parent = "organizations/${org}";
                email = "ops@scottylabs.org";
                language_tag = "en-US";
                notification_category_subscriptions = [ "ALL" ];
              };
              purchases = {
                parent = "organizations/${org}";
                email = "purchases@scottylabs.org";
                language_tag = "en-US";
                notification_category_subscriptions = [ "BILLING" ];
              };
            };

            resource.google_iam_workload_identity_pool = lib.mapAttrs (_: p: {
              project = projects.${p.project}.id;
              depends_on = [ "google_project_service.${p.project}_iam" ];
              workload_identity_pool_id = p.pool;
              display_name = p.pool;
              description = p.description or null;
            }) pools;

            resource.google_iam_workload_identity_pool_provider = lib.mapAttrs (name: p: {
              project = projects.${p.project}.id;
              workload_identity_pool_id = "\${google_iam_workload_identity_pool.${name}.workload_identity_pool_id}";
              workload_identity_pool_provider_id = "openbao";
              display_name = p.provider or null;
              attribute_mapping."google.subject" = "assertion.sub";
              oidc = {
                issuer_uri = "https://secrets.scottylabs.org/v1/identity/oidc";
                allowed_audiences = [ p.audience ];
              };
            }) pools;

            resource.google_service_account = lib.mapAttrs (_: sa: {
              inherit (sa) project account_id display_name;
              description = sa.description or null;
            }) serviceAccounts;

            resource.google_service_account_iam_binding = lib.mapAttrs (name: sa: {
              service_account_id = "\${google_service_account.${name}.name}";
              role = "roles/iam.workloadIdentityUser";
              members = [
                "principal://iam.googleapis.com/\${google_iam_workload_identity_pool.${sa.pool}.name}/subject/${atlantisEntity}"
              ];
            }) serviceAccounts;
          }
        ];
      };
    };
}

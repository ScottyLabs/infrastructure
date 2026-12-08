# Google Groups

A project can list CMU Google Groups for governance to keep in sync with its leads and members through [Grouper](../grouper.md). Each group has a `kind` that decides who can post to it and who manages it:

```yaml
google_groups:
  - email: sl-<project>@andrew.cmu.edu
    kind: contact
```

| Kind | Managers | Who can post |
| -- | -- | -- |
| `contact` | tech director | Anyone on the web |
| `discussion` | tech director, leads, and members | Group members |
| `announce` | tech director, leads, and members | Group managers |

Every kind has the project's leads and members as members, including the parent team's. A project's `sl-<project>` group is its inbox and should be a `contact` group.

Request the group with Grouper management, then have its owner add `scottylabs-svc` to its `Owners-Include` group in Grouper. Governance sets the group's Grouper groups under `Apps:GoogleApps:andrew.cmu.edu:Groups:<group>`:

| Grouper group | Members |
| -- | -- |
| `Owners-Include` | `access:sl-admin` and `scottylabs-svc` |
| `Managers-Include` | `scottylabs-svc`, the tech director, and the project's members for `discussion` and `announce` |
| `Members-Include` | `committees:tech:teams:<project>:members` |

Grouper controls the group's members, so people outside the project can't be added. Governance also sets the group's settings to match its kind:

| Setting | `contact` | `discussion` | `announce` |
| -- | -- | -- | -- |
| Who can see group | Organization members | Organization members | Organization members |
| Who can join group | Only invited users | Only invited users | Only invited users |
| Who can modify group details | Group owners | Group owners | Group owners |
| Who can view conversations | Group members | Group members | Group members |
| Who can post | Anyone on the web | Group members | Group managers |
| Who can view members | Group members | Group members | Group members |
| Who can modify custom roles | Group owners | Group owners | Group owners |
| Who can contact group owners | Group members | Group members | Group members |
| Who can view member email addresses | Group members | Group members | Group members |
| Allow email posting | On | On | On |
| Allow web posting | On | On | On |
| Conversation history | On | On | On |
| Collaborative inbox | On | Off | Off |
| Who can reply privately to authors | Group members | Group members | Group members |
| Who can attach files | Anyone on the web | Group members | Group managers |
| Who can moderate content | Group members | Group managers | Group managers |
| Who can moderate metadata | Group members | Group managers | Group managers |
| Who can post as group | Group members | Group managers | Group managers |
| Default sender | Group address | Author's address | Group address |
| Subject prefix | `[<group>]` | `[<group>]` | `[<group>]` |
| Post replies to | The author of the message only | All group members | The author of the message only |
| Conversation mode | On | On | On |

Replies sent with "Reply all" also reach the group, so other members see them.

## Organization groups

Each group in [`data/grouper.yaml`](https://git.cmu.dev/ScottyLabs/governance/src/branch/main/data/grouper.yaml) gets its members from one or more [Grouper](../grouper.md) groups in `members` and its settings from its `kind`.

```yaml
sl-members:
  members: ref:members
  managers: ref:roles:exec
  kind: announce
sl-ops:
  # When several are listed, they're combined into access:<name>
  members:
    - ref:roles:exec
    - ref:committees:tech:roles:all
    - ref:committees:labrador:roles:all
  kind: contact
  aliases:
    - ops@scottylabs.org
    - "*@scottylabs.org"
```

Cloudflare forwards mail sent to a group's `aliases` to the group, so a group with aliases must be a `contact` group. An alias can be the catch-all `*@scottylabs.org`. For a new alias to work, its group must also confirm Cloudflare's verification email, as with the [email](email.md) feature.

Governance makes `access:sl-admin` the owners and managers of each of these groups and adds the groups in `managers` as managers. Only managers can post to an `announce` group.

## Manual groups

Groups that haven't been converted to Grouper yet have `manual: true`. Governance sets their members directly in Google Groups, which requires `scottylabs-svc@andrew.cmu.edu` as one of the group's managers, and managers of `discussion` and `announce` groups can add people outside the project. This option will be removed once every group is converted.

# Grouper

ScottyLabs keeps its committees, roles, and members in CMU's [Grouper](https://grouper.andrew.cmu.edu), under the folder `Community:Department:ScottyLabs`.

## Folders

```
Community:Department:ScottyLabs
├── ref                              membership and roles
│   ├── members                      nests every committees:<committee>:members
│   ├── roles
│   │   ├── director                 Director of ScottyLabs
│   │   ├── exec                     nests roles:director and every committees:<committee>:roles:director
│   │   └── officers                 nests roles:director and every committees:<committee>:roles:all
│   └── committees
│       └── <committee>
│           ├── members              nests general, roles:all, and every teams:<team>:members
│           ├── general              members in no role and no team
│           ├── roles
│           │   ├── all              nests every role here and every teams:<team>:roles:all
│           │   ├── director
│           │   └── <role>           a role in no team, such as head-of-logistics
│           └── teams
│               └── <team>
│                   ├── members      nests general, roles:all, and the committee's roles:director
│                   ├── general      members in no role
│                   └── roles
│                       ├── all      nests every role in the team
│                       └── <role>   a role in the team, such as head-of-marketing
└── access                           access to services
    └── <group>                      nests ref groups only
```

The `director`, `general`, and `<role>` groups directly contain members, while the other groups only nest groups.

## Management

Governance creates the folders and groups above, and sets the members of every `director` and `<role>` group and of every group under `committees:tech`. To change any of these, including adding a role or team, open a pull request on governance.

The members of the other `general` groups are added in the Grouper UI:

- A committee's `roles:director` can edit every `general` group in its committee, including its teams'.
- A team's `roles:all` can edit its team's `general` group.

## Committees

The committees, their teams, and their roles are listed in [`data/committees.yaml`](https://git.cmu.dev/ScottyLabs/governance/src/branch/main/data/committees.yaml). Tech's roles and teams come from governance teams instead:

```
tech
├── members
├── roles
│   ├── all
│   ├── director
│   └── <team>-lead   leads of governance team <team>
└── teams
    └── <project>     a governance project, or a governance team without projects
        ├── members   nests general, the roles:<team>-lead of its governance team, and roles:director
        └── general   members of the project and its governance team
```

## Access groups

```
access
└── google-play       nests committees:tech:roles:director and each committees:tech:teams:<project>:members with a Google Play app
```

`google-play` enables Google Play on its members' accounts. Play Console permissions are set by governance's `google_play` axis.

The other access groups come from Google Groups that list several groups in `includes`, described below.

## Google Groups

Each Google Group in [`data/grouper.yaml`](https://git.cmu.dev/ScottyLabs/governance/src/branch/main/data/grouper.yaml) gets its members from one or more Grouper groups in `includes`.

```yaml
sl-exec: ref:roles:exec
sl-ops:
  # When several are included, they're combined into access:<name>
  includes:
    - ref:roles:exec
    - ref:committees:tech:roles:all
    - ref:committees:labrador:roles:all
  aliases:
    - ops@scottylabs.org
    - "*@scottylabs.org"
```

Cloudflare forwards mail sent to a group's `aliases`, which can include the catch-all `*@scottylabs.org`, to the group. For a new alias to work, its group must accept posts from outside CMU and confirm Cloudflare's verification email.

Governance makes `access:sl-admin` managers of each Google Group so they can change its settings, though its members should only be changed in Grouper.

A project's [Google Groups](features.md#google-groups) are synced from its `committees:tech:teams:<project>:members` group instead. Their managers are the tech director, plus the project's members for `discussion` and `announce` groups.

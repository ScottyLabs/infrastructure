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
│                   ├── members      nests general and roles:all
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
        ├── members   nests general and the roles:<team>-lead of its governance team
        └── general   members of the project and its governance team
```

## Access groups

```
access
├── google-play       nests committees:tech:roles:director and each committees:tech:teams:<project>:members with a Google Play app
├── sl-admin          nests committees:tech:roles:director and committees:tech:roles:devops-lead
└── sl-ops            nests committees:tech:roles:all and committees:labrador:roles:all
```

`google-play` enables Google Play on its members' accounts. Play Console permissions are set by governance's `google_play` axis.

## Google Groups

| Google Group | Grouper group |
| --- | --- |
| `sl-members` | `ref:members` |
| `sl-exec` | `ref:roles:exec` |
| `sl-internal` | `ref:roles:officers` |
| `sl-<committee>` | `committees:<committee>:members` |
| `sl-<committee>-leadership` | `committees:<committee>:roles:all` |
| `sl-sponsorship` | `committees:finance:teams:sponsorship:members` |
| `sl-purchasing` | `committees:finance:teams:purchasing:members` |
| `sl-ops` | `access:sl-ops` |
| `sl-admin` | `access:sl-admin` |
| a project's contact groups, such as `sl-<project>` | `committees:tech:teams:<project>:members` |

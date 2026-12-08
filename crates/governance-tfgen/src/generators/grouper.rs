use std::collections::{BTreeMap, BTreeSet};

use governance_core::loader::GovernanceData;
use governance_schema::committees::{Committee, Role};
use governance_schema::grouper::Source;
use governance_schema::team::{GoogleGroupKind, Repo, Team};
use serde_json::{Value, json};

use crate::tf_json::TfJsonFile;

const ROOT: &str = "Community:Department:ScottyLabs";
const GOOGLE_GROUPS_ROOT: &str = "Apps:GoogleApps:andrew.cmu.edu:Groups";

pub fn generate(data: &GovernanceData) -> Result<TfJsonFile, String> {
    let mut g = Grouper::default();

    g.folder("ref", None);
    g.folder("ref:roles", None);
    g.folder("ref:committees", None);
    let director = g.leaf(
        "ref:roles:director",
        None,
        [data.committees.director.as_str()],
    );

    let tech = g.tech(data);
    let mut members = vec![tech.members];
    let mut directors = vec![director.clone(), tech.director.clone()];
    let mut officers = vec![director, tech.roles.clone()];

    for (slug, committee) in &data.committees.committees.other {
        let c = g.committee(slug, committee);
        members.push(c.members);
        directors.push(c.director);
        officers.push(c.roles);
    }

    g.rollup("ref:members", members);
    g.rollup("ref:roles:exec", directors);
    g.rollup("ref:roles:officers", officers);

    g.folder("access", None);
    let mut google_play = vec![tech.director.clone()];
    google_play.extend(tech.google_play);
    g.rollup("access:google-play", google_play);

    let tech_director = tech.director;

    for (name, group) in &data.grouper {
        if let Source::Nested(paths) = &group.members {
            let nested = paths
                .iter()
                .map(|path| g.existing_group(path))
                .collect::<Result<Vec<_>, _>>()?;
            g.rollup(&format!("access:{name}"), nested);
        }
    }

    // Every synced Google Group is owned and managed by access:sl-admin
    let sl_admin = g.existing_group("access:sl-admin")?;

    for (name, group) in &data.grouper {
        let members = match &group.members {
            Source::Group(path) => g.existing_group(path)?,
            Source::Nested(_) => group_ref(&format!("access:{name}")),
        };

        let mut managers = vec![sl_admin.clone()];
        let extra = match &group.managers {
            Some(Source::Group(path)) => std::slice::from_ref(path),
            Some(Source::Nested(paths)) => paths.as_slice(),
            None => &[],
        };
        for path in extra {
            managers.push(g.existing_group(path)?);
        }

        g.google_group(name, &members, managers, &sl_admin);
    }

    for file in &data.teams {
        for project in &file.team.projects {
            for group in project.google_groups.iter().filter(|g| !g.manual) {
                let name = group.email.split('@').next().unwrap_or_default();
                let path = format!("ref:committees:tech:teams:{}:members", project.group.slug);
                let members = g.existing_group(&path)?;

                let managers = match group.kind {
                    GoogleGroupKind::Contact => vec![tech_director.clone()],
                    GoogleGroupKind::Discussion | GoogleGroupKind::Announce => {
                        vec![tech_director.clone(), members.clone()]
                    }
                };
                g.google_group(name, &members, managers, &sl_admin);
            }
        }
    }

    Ok(g.tf)
}

/// References to the groups of a committee that `ref` and `access` nest
struct CommitteeGroups {
    members: String,
    director: String,
    roles: String,
}

struct TechGroups {
    members: String,
    director: String,
    roles: String,
    google_play: Vec<String>,
}

/// A governance project, or a governance team without projects
struct TechProject<'a> {
    slug: &'a str,
    name: &'a str,
    people: BTreeSet<&'a str>,
    repos: &'a [Repo],
}

#[derive(Default)]
struct Grouper {
    tf: TfJsonFile,
}

impl Grouper {
    fn committee(&mut self, slug: &str, committee: &Committee) -> CommitteeGroups {
        let base = format!("ref:committees:{slug}");
        self.folder(&base, Some(&committee.name));
        self.folder(&format!("{base}:roles"), None);
        let general = self.group(&format!("{base}:general"), None);
        let director = self.leaf(
            &format!("{base}:roles:director"),
            None,
            [committee.director.as_str()],
        );
        self.privileges(&general, &director);

        let mut roles = vec![director.clone()];
        roles.extend(self.roles(&base, &committee.roles));
        let mut members = vec![general];

        if !committee.teams.is_empty() {
            self.folder(&format!("{base}:teams"), None);
        }
        for (team_slug, team) in &committee.teams {
            let team_base = format!("{base}:teams:{team_slug}");
            self.folder(&team_base, Some(&team.name));
            self.folder(&format!("{team_base}:roles"), None);
            let team_general = self.group(&format!("{team_base}:general"), None);
            self.privileges(&team_general, &director);

            let team_roles = self.roles(&team_base, &team.roles);
            let team_all = self.rollup(&format!("{team_base}:roles:all"), team_roles);
            self.privileges(&team_general, &team_all);
            roles.push(team_all.clone());

            let team_members = vec![team_general, team_all, director.clone()];
            members.push(self.rollup(&format!("{team_base}:members"), team_members));
        }

        let all = self.rollup(&format!("{base}:roles:all"), roles);
        members.push(all.clone());
        CommitteeGroups {
            members: self.rollup(&format!("{base}:members"), members),
            director,
            roles: all,
        }
    }

    fn tech(&mut self, data: &GovernanceData) -> TechGroups {
        let base = "ref:committees:tech";
        let tech_director = data.tech_director();
        self.folder(base, Some(&data.committees.committees.tech.name));
        self.folder(&format!("{base}:roles"), None);
        self.folder(&format!("{base}:teams"), None);
        let director = self.leaf(&format!("{base}:roles:director"), None, [tech_director]);

        let mut roles = vec![director.clone()];
        let mut members = Vec::new();
        let mut google_play = Vec::new();

        for file in &data.teams {
            let team = &file.team;
            let slug = &team.group.slug;
            // The loader adds the tech director to every team's leads
            let leads = team
                .leads
                .iter()
                .map(String::as_str)
                .filter(|l| *l != tech_director);
            let lead = self.leaf(&format!("{base}:roles:{slug}-lead"), None, leads);
            roles.push(lead.clone());

            for project in tech_projects(team) {
                let project_base = format!("{base}:teams:{}", project.slug);
                self.folder(&project_base, Some(project.name));
                let general = project
                    .people
                    .into_iter()
                    .filter(|p| !team.leads.contains(*p));
                let general = self.leaf(&format!("{project_base}:general"), None, general);
                let nested = vec![general, lead.clone(), director.clone()];
                let project_members = self.rollup(&format!("{project_base}:members"), nested);
                if project
                    .repos
                    .iter()
                    .any(|r| r.features.mobile_app.is_some())
                {
                    google_play.push(project_members.clone());
                }
                members.push(project_members);
            }
        }

        let all = self.rollup(&format!("{base}:roles:all"), roles);
        members.push(all.clone());
        TechGroups {
            members: self.rollup(&format!("{base}:members"), members),
            director,
            roles: all,
            google_play,
        }
    }

    fn roles(&mut self, base: &str, roles: &BTreeMap<String, Role>) -> Vec<String> {
        roles
            .iter()
            .map(|(slug, role)| {
                let people = role.members.iter().map(String::as_str);
                self.leaf(&format!("{base}:roles:{slug}"), Some(&role.name), people)
            })
            .collect()
    }

    fn folder(&mut self, path: &str, display: Option<&str>) {
        let mut body = json!({ "name": format!("{ROOT}:{path}") });
        if let Some(display) = display {
            body["display_extension"] = json!(display);
        }
        if let Some((parent, _)) = path.rsplit_once(':') {
            body["depends_on"] = json!([format!("grouper_folder.{}", key(parent))]);
        }
        self.tf.add_resource("grouper_folder", &key(path), body);
    }

    /// Reference to a group governance creates
    fn existing_group(&self, path: &str) -> Result<String, String> {
        let groups = self.tf.resource.get("grouper_group");
        if !groups.is_some_and(|groups| groups.contains_key(&key(path))) {
            return Err(format!(
                "grouper.yaml: governance doesn't create a group at {path}"
            ));
        }

        Ok(group_ref(path))
    }

    /// A group whose members are edited in the Grouper UI
    fn group(&mut self, path: &str, display: Option<&str>) -> String {
        let (folder, _) = path.rsplit_once(':').expect("groups are inside a folder");
        let mut body = json!({
            "name": format!("{ROOT}:{path}"),
            "depends_on": [format!("grouper_folder.{}", key(folder))],
        });
        if let Some(display) = display {
            body["display_extension"] = json!(display);
        }
        self.tf.add_resource("grouper_group", &key(path), body);
        group_ref(path)
    }

    /// A group of people set by governance
    fn leaf<'a>(
        &mut self,
        path: &str,
        display: Option<&str>,
        people: impl IntoIterator<Item = &'a str>,
    ) -> String {
        let group = self.group(path, display);
        let people: BTreeSet<&str> = people.into_iter().collect();
        let mut body = json!({ "group": group });
        if !people.is_empty() {
            body["subjects"] = json!({ "ldap": people });
        }
        self.tf
            .add_resource("grouper_group_members", &key(path), body);
        group
    }

    /// A group that only nests other groups
    fn rollup(&mut self, path: &str, groups: Vec<String>) -> String {
        let group = self.group(path, None);
        let body = json!({ "group": group, "groups": groups });
        self.tf
            .add_resource("grouper_group_members", &key(path), body);
        group
    }

    /// Owners, managers, and members of a Google Group
    fn google_group(&mut self, name: &str, members: &str, managers: Vec<String>, admins: &str) {
        let svc = json!({ "ldap": ["scottylabs-svc"] });
        let owners = json!({ "groups": [admins], "subjects": svc });
        let managers = json!({ "groups": managers, "subjects": svc });

        self.google_group_part(name, "Owners-Include", owners);
        self.google_group_part(name, "Managers-Include", managers);
        self.google_group_part(name, "Members-Include", json!({ "groups": [members] }));
    }

    /// Sets the members of one of the Grouper groups CMU created for a Google Group
    fn google_group_part(&mut self, name: &str, part: &str, mut members: Value) {
        let key = key(&format!("google:{name}:{part}"));
        let lookup = json!({ "name": format!("{GOOGLE_GROUPS_ROOT}:{name}:{part}") });
        self.tf.add_data("grouper_group", &key, lookup);

        members["group"] = json!(format!("${{data.grouper_group.{key}.id}}"));
        self.tf.add_resource("grouper_group_members", &key, members);
    }

    /// Lets the members of `editors` edit the members of `group` in the Grouper UI
    fn privileges(&mut self, group: &str, editors: &str) {
        let name = format!("{}__by__{}", ref_key(group), ref_key(editors));
        let body = json!({
            "group": group,
            "subject_group": editors,
            "privileges": ["read", "update"],
        });
        self.tf
            .add_resource("grouper_group_privileges", &name, body);
    }
}

fn tech_projects(team: &Team) -> Vec<TechProject<'_>> {
    if team.projects.is_empty() {
        return vec![TechProject {
            slug: &team.group.slug,
            name: &team.group.name,
            people: team.all_members().collect(),
            repos: &team.group.repos,
        }];
    }
    team.projects
        .iter()
        .map(|p| TechProject {
            slug: &p.group.slug,
            name: &p.group.name,
            people: team.project_members(p).collect(),
            repos: &p.group.repos,
        })
        .collect()
}

fn key(path: &str) -> String {
    path.replace(':', "__").replace('-', "_")
}

fn group_ref(path: &str) -> String {
    format!("${{grouper_group.{}.id}}", key(path))
}

// The resource key inside a `${grouper_group.<key>.id}` reference
fn ref_key(group: &str) -> &str {
    group
        .trim_start_matches("${grouper_group.")
        .trim_end_matches(".id}")
}

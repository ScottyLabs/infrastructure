use std::collections::{BTreeMap, BTreeSet};

use governance_core::loader::GovernanceData;
use governance_core::org::{cmu, services};
use governance_schema::committees::{Committee, Role};
use governance_schema::groups::{Source, SyncedGroup};
use governance_schema::team::{GoogleGroupKind, Repo, Team};
use serde_json::{Value, json};

use crate::tf_json::TfJsonFile;

const ROOT: &str = services::GROUPER.account;
const GOOGLE_GROUPS_ROOT: &str = cmu::GROUPER_GOOGLE_GROUPS;

pub fn generate(data: &GovernanceData) -> Result<TfJsonFile, String> {
    let mut g = Grouper::new(data);
    g.access_groups(data)?;
    g.google_groups(data)?;

    Ok(g.tf)
}

/// Groups that groups.yaml's `members` and `managers` can name
pub fn group_paths(data: &GovernanceData) -> BTreeSet<String> {
    let mut paths = Grouper::new(data).paths;
    paths.extend(nested_access(data).map(|(path, _)| path));

    paths
}

/// Members of each group made up only of team members
pub fn team_groups(data: &GovernanceData) -> BTreeMap<String, BTreeSet<String>> {
    let g = Grouper::new(data);

    g.paths
        .iter()
        .filter_map(|path| {
            let members = g.team_members.get(&group_ref(path))?;
            Some((path.clone(), members.clone()))
        })
        .collect()
}

/// Team members of a groups.yaml entry backed by one team group
pub fn team_members<'a>(
    team_groups: &'a BTreeMap<String, BTreeSet<String>>,
    group: &SyncedGroup,
) -> Option<&'a BTreeSet<String>> {
    match &group.members {
        Source::Group(path) => team_groups.get(path),
        Source::Nested(_) => None,
    }
}

/// Each `access:<name>` group and the groups it combines
fn nested_access(data: &GovernanceData) -> impl Iterator<Item = (String, &[String])> {
    data.groups
        .iter()
        .filter_map(|(name, group)| match &group.members {
            Source::Nested(paths) => Some((format!("access:{name}"), paths.as_slice())),
            Source::Group(_) => None,
        })
}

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
    paths: BTreeSet<String>,
    team_members: BTreeMap<String, BTreeSet<String>>,
}

impl Grouper {
    /// Every group that comes from committees.yaml and the team files
    fn new(data: &GovernanceData) -> Self {
        let mut g = Self::default();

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
        let mut officers = vec![director, tech.roles];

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
        let mut google_play = vec![tech.director];
        google_play.extend(tech.google_play);
        g.rollup("access:google-play", google_play);

        g
    }

    fn access_groups(&mut self, data: &GovernanceData) -> Result<(), String> {
        for (path, nested) in nested_access(data) {
            let nested = nested
                .iter()
                .map(|nested| self.existing_group(nested))
                .collect::<Result<Vec<_>, _>>()?;
            self.rollup(&path, nested);
        }

        Ok(())
    }

    /// Sets each Google Group's owners, managers, and members through Grouper
    fn google_groups(&mut self, data: &GovernanceData) -> Result<(), String> {
        let sl_admin = self.existing_group("access:sl-admin")?;
        let tech_director = self.existing_group("ref:committees:tech:roles:director")?;

        for (name, group) in &data.groups {
            let members = match &group.members {
                Source::Group(path) => self.existing_group(path)?,
                Source::Nested(_) => group_ref(&format!("access:{name}")),
            };

            let mut managers = vec![sl_admin.clone()];
            for path in group.managers.iter().flat_map(Source::paths) {
                managers.push(self.existing_group(path)?);
            }

            self.google_group(name, &members, managers, &sl_admin);
        }

        for file in &data.teams {
            for project in &file.team.projects {
                for group in &project.google_groups {
                    let name = group.email.split('@').next().unwrap_or_default();
                    let path = format!("ref:committees:tech:teams:{}:members", project.group.slug);
                    let members = self.existing_group(&path)?;

                    let managers = match group.kind {
                        GoogleGroupKind::Contact => vec![tech_director.clone()],
                        GoogleGroupKind::Discussion | GoogleGroupKind::Announce => {
                            vec![tech_director.clone(), members.clone()]
                        }
                    };
                    self.google_group(name, &members, managers, &sl_admin);
                }
            }
        }

        Ok(())
    }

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

        let director = self.team_leaf(&format!("{base}:roles:director"), [tech_director]);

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
            let lead = self.team_leaf(&format!("{base}:roles:{slug}-lead"), leads);
            roles.push(lead.clone());

            for project in tech_projects(team) {
                let project_base = format!("{base}:teams:{}", project.slug);
                self.folder(&project_base, Some(project.name));

                let general = project
                    .people
                    .into_iter()
                    .filter(|p| !team.leads.contains(*p));
                let general = self.team_leaf(&format!("{project_base}:general"), general);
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

    fn existing_group(&self, path: &str) -> Result<String, String> {
        if !self.paths.contains(path) {
            return Err(format!("unknown Grouper group {path}"));
        }

        Ok(group_ref(path))
    }

    /// A group whose members governance doesn't set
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
        self.paths.insert(path.to_string());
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

    /// A group of team members
    fn team_leaf<'a>(&mut self, path: &str, members: impl IntoIterator<Item = &'a str>) -> String {
        let members: BTreeSet<&str> = members.into_iter().collect();
        let group = self.leaf(path, None, members.iter().copied());
        let members = members.into_iter().map(String::from).collect();
        self.team_members.insert(group.clone(), members);

        group
    }

    /// A group that only nests other groups
    fn rollup(&mut self, path: &str, groups: Vec<String>) -> String {
        let team_members = groups
            .iter()
            .map(|g| self.team_members.get(g))
            .collect::<Option<Vec<_>>>()
            .map(|sets| sets.into_iter().flatten().cloned().collect());

        let group = self.group(path, None);
        let body = json!({ "group": group, "groups": groups });
        self.tf
            .add_resource("grouper_group_members", &key(path), body);

        if let Some(members) = team_members {
            self.team_members.insert(group.clone(), members);
        }

        group
    }

    /// Owners, managers, and members of a Google Group, with the service account as an owner and manager
    fn google_group(&mut self, name: &str, members: &str, managers: Vec<String>, admins: &str) {
        let svc = json!({ "ldap": [cmu::SERVICE_ACCOUNT] });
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

/// The resource key inside a `${grouper_group.<key>.id}` reference
fn ref_key(group: &str) -> &str {
    group
        .trim_start_matches("${grouper_group.")
        .trim_end_matches(".id}")
}

//! Match the original observations of one room. Coordinates are scoped to a scan epoch.
//! Decisions reference source IDs, so recomputing the projection never consumes evidence.
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

type V3 = [f64; 3];
fn sub(a: V3, b: V3) -> V3 {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}
fn dot(a: V3, b: V3) -> f64 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}
fn length(a: V3) -> f64 {
    dot(a, a).sqrt()
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Source {
    id: String,
    label: Option<String>,
    #[serde(rename = "photoID")]
    photo: Option<String>,
    #[serde(rename = "epochID")]
    epoch: Option<String>,
    #[serde(rename = "surfaceID")]
    surface: Option<String>,
    #[serde(rename = "wallID")]
    wall: Option<String>,
    point: Option<V3>,
    ray: Option<Ray>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Ray {
    origin_meters: V3,
    direction_unit: V3,
    wall_intersection_meters: Option<V3>,
    wall_corners: Option<[V3; 4]>,
}

#[derive(Clone, Debug, Deserialize, Serialize, Ord, PartialOrd, PartialEq, Eq)]
pub struct Pair {
    first: String,
    second: String,
}
impl Pair {
    fn new(a: &str, b: &str) -> Self {
        let (first, second) = if a < b { (a, b) } else { (b, a) };
        Self {
            first: first.to_owned(),
            second: second.to_owned(),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Answer {
    Same,
    Different,
    Unknown,
}
#[derive(Deserialize)]
pub struct Decision {
    pair: Pair,
    answer: Answer,
}

#[derive(Serialize)]
pub struct Matches {
    groups: Vec<Vec<String>>,
    reviews: BTreeSet<Pair>,
}

#[derive(Clone, Copy, PartialEq, PartialOrd)]
enum Evidence {
    Conflict,
    None,
    Plausible,
    Strong,
}

fn bbox(corners: &[V3; 4], horizontal: V3) -> [f64; 4] {
    let mut bounds = [
        f64::INFINITY,
        f64::INFINITY,
        f64::NEG_INFINITY,
        f64::NEG_INFINITY,
    ];
    for point in corners {
        let x = dot(*point, horizontal);
        bounds = [
            bounds[0].min(x),
            bounds[1].min(point[1]),
            bounds[2].max(x),
            bounds[3].max(point[1]),
        ];
    }
    bounds
}

// A projected box describes the backdrop. Require independent viewpoints, agreement
// of their forward rays, and substantial overlap on the same bounded wall.
fn projected_match(a: &Ray, b: &Ray) -> Evidence {
    use Evidence::*;
    let (Some(ca), Some(cb), Some(ha), Some(hb)) = (
        &a.wall_corners,
        &b.wall_corners,
        a.wall_intersection_meters,
        b.wall_intersection_meters,
    ) else {
        return Evidence::None;
    };
    let tangent = sub(ca[1], ca[0]); // lower-left to lower-right in wall coordinates
    let norm = tangent[0].hypot(tangent[2]);
    if norm < 0.01 {
        return None;
    }
    let h = [tangent[0] / norm, 0., tangent[2] / norm];
    let (ra, rb) = (bbox(ca, h), bbox(cb, h));
    let area = |r: [f64; 4]| (r[2] - r[0]) * (r[3] - r[1]);
    let intersection = (ra[2].min(rb[2]) - ra[0].max(rb[0])).max(0.)
        * (ra[3].min(rb[3]) - ra[1].max(rb[1])).max(0.);
    if intersection <= 0. {
        return Conflict;
    }
    let coverage = intersection / area(ra).min(area(rb));
    let iou = intersection / (area(ra) + area(rb) - intersection);
    if coverage < 0.48 || iou < 0.22 {
        return None;
    }
    let delta = sub(b.origin_meters, a.origin_meters);
    let (d, e) = (a.direction_unit, b.direction_unit);
    let cos = dot(d, e).clamp(-1., 1.);
    let angle = cos.acos().to_degrees();
    if length(delta) < 0.3 || !(6.0..=75.0).contains(&angle) {
        return Plausible;
    }
    let t = (dot(delta, d) - cos * dot(delta, e)) / (1. - cos * cos);
    let u = cos * t - dot(delta, e);
    if t <= 0. || u <= 0. {
        return None;
    }
    let miss = length(std::array::from_fn(|i| t * d[i] - u * e[i] - delta[i]));
    let near_wall = (length(sub(ha, a.origin_meters)) - t).abs() <= 0.7
        && (length(sub(hb, b.origin_meters)) - u).abs() <= 0.7;
    if miss <= 0.22 && near_wall && coverage >= 0.65 && iou >= 0.34 {
        Strong
    } else if miss <= 0.35 && near_wall {
        Plausible
    } else {
        None
    }
}

fn evidence(a: &Source, b: &Source) -> Evidence {
    use Evidence::*;
    if a.photo.is_some() && a.photo == b.photo {
        return Conflict;
    }
    if a.label.is_none() || a.label != b.label || a.epoch.is_none() || a.epoch != b.epoch {
        return None;
    }
    if a.wall.is_some() && b.wall.is_some() && a.wall != b.wall {
        return Conflict;
    }
    if let (Some(x), Some(y)) = (&a.surface, &b.surface) {
        return if x == y { Strong } else { Conflict };
    }
    if a.wall.is_none() || b.wall.is_none() {
        return None;
    }
    let radiator = a.label.as_deref() == Some("radiator");
    if let (Some(x), Some(y)) = (a.point, b.point) {
        let distance = length(sub(x, y));
        let tolerance = if radiator { 0.15 } else { 0.06 };
        return if distance <= tolerance && a.surface.is_none() && b.surface.is_none() {
            Strong
        } else if distance <= 2. * tolerance {
            Plausible
        } else {
            Conflict
        };
    }
    if radiator {
        if let (Some(x), Some(y)) = (&a.ray, &b.ray) {
            return projected_match(x, y);
        }
    }
    None
}

pub fn resolve(
    sources: &[Source],
    decisions: &[Decision],
    suggestions: &[Pair],
    previous_groups: &[Vec<String>],
) -> Matches {
    let mut groups: Vec<Vec<usize>> = (0..sources.len()).map(|i| vec![i]).collect();
    let mut reviews = BTreeSet::new();
    let pair = |i: usize, j: usize| Pair::new(&sources[i].id, &sources[j].id);
    let answers: BTreeMap<_, _> = decisions
        .iter()
        .map(|d| (Pair::new(&d.pair.first, &d.pair.second), d.answer))
        .collect();
    let suggested: BTreeSet<_> = suggestions
        .iter()
        .map(|p| Pair::new(&p.first, &p.second))
        .collect();
    // A user veto, an undecided question, or two detections on one photo
    // also prevents an indirect automatic merge via a third observation.
    let forbidden = |i: usize, j: usize| {
        (sources[i].photo.is_some() && sources[i].photo == sources[j].photo)
            || answers.get(&pair(i, j)) == Some(&Answer::Different)
    };
    let veto =
        |i: usize, j: usize| forbidden(i, j) || answers.get(&pair(i, j)) == Some(&Answer::Unknown);
    let mut join = |p: &Pair, automatic: bool| {
        let group = |id: &str| {
            groups
                .iter()
                .position(|g| g.iter().any(|&i| sources[i].id == id))
        };
        let (Some(a), Some(b)) = (group(&p.first), group(&p.second)) else {
            return;
        };
        let agrees = |i: usize, j: usize| {
            !veto(i, j) && (!automatic || evidence(&sources[i], &sources[j]) == Evidence::Strong)
        };
        if a != b
            && groups[a]
                .iter()
                .all(|&i| groups[b].iter().all(|&j| agrees(i, j)))
        {
            let removed = groups.remove(a.max(b));
            groups[a.min(b)].extend(removed);
        }
    };
    for (p, answer) in &answers {
        if *answer == Answer::Same {
            join(p, false)
        }
    }
    // A previous group is one candidate on the next capture, provided its
    // measurements still agree. An explicit split overrides every prior link.
    for previous in previous_groups {
        for (index, first) in previous.iter().enumerate() {
            for second in &previous[index + 1..] {
                join(&Pair::new(first, second), true)
            }
        }
    }
    let mut edges = BTreeMap::new();
    let mut neighbors = vec![vec![]; groups.len()];
    for (a, ga) in groups.iter().enumerate() {
        for (b, gb) in groups.iter().enumerate().skip(a + 1) {
            let mut candidates = Vec::new();
            let mut strong = true;
            let mut blocked = false;
            for &i in ga {
                for &j in gb {
                    let p = pair(i, j);
                    let result = evidence(&sources[i], &sources[j]);
                    let deferred = answers.get(&p) == Some(&Answer::Unknown);
                    if deferred {
                        reviews.insert(p.clone());
                    }
                    blocked |= forbidden(i, j) || result == Evidence::Conflict;
                    strong &= !deferred && result == Evidence::Strong;
                    if deferred || result >= Evidence::Plausible || suggested.contains(&p) {
                        candidates.push(p);
                    }
                }
            }
            if blocked || candidates.is_empty() {
                continue;
            }
            neighbors[a].push(b);
            neighbors[b].push(a);
            edges.insert((a, b), (strong, candidates));
        }
    }
    let mut seen = BTreeSet::new();
    let mut output = Vec::new();
    for start in 0..groups.len() {
        if !seen.insert(start) {
            continue;
        }
        let mut component = vec![start];
        let mut k = 0;
        while k < component.len() {
            for &next in &neighbors[component[k]] {
                if seen.insert(next) {
                    component.push(next)
                }
            }
            k += 1;
        }
        // Every possible identity in a component must independently agree with
        // every other one. Never choose the nearest of two competing radiators.
        // Three independent candidates remain a review even when their measured
        // centres are close. A shared, stable opening ID supplies exact identity.
        let first = &sources[groups[start][0]];
        let same_opening = first.surface.is_some()
            && component.iter().flat_map(|&g| &groups[g]).all(|&i| {
                sources[i].surface == first.surface
                    && sources[i].epoch == first.epoch
                    && sources[i].label == first.label
            });
        let mut unanimous = component.len() <= 2 || same_opening;
        let mut pending = Vec::new();
        for (n, &i) in component.iter().enumerate() {
            for &j in &component[n + 1..] {
                match edges.get(&(i.min(j), i.max(j))) {
                    Some((strong, candidates)) => {
                        unanimous &= *strong;
                        pending.extend(candidates.iter().cloned());
                    }
                    None => unanimous = false,
                }
            }
        }
        if unanimous {
            let members = component
                .iter()
                .flat_map(|&g| groups[g].iter().copied())
                .collect();
            output.push(members);
        } else {
            reviews.extend(pending);
            output.extend(component.iter().map(|&g| groups[g].clone()));
        }
    }
    let groups = output
        .into_iter()
        .filter(|g| g.len() > 1)
        .map(|mut g| {
            g.sort_by_key(|&i| (sources[i].photo.is_some(), sources[i].id.as_str()));
            g.into_iter().map(|i| sources[i].id.clone()).collect()
        })
        .collect();
    Matches { groups, reviews }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn resolve(s: &[Source], d: &[Decision], p: &[Pair]) -> Matches {
        super::resolve(s, d, p, &[])
    }

    fn point(id: &str, photo: &str, x: f64) -> Source {
        serde_json::from_value(
            json!({"id":id,"photoID":photo,"label":"radiator","epochID":"scan",
            "wallID":"wall","point":[x,0.5,-2.0]}),
        )
        .unwrap()
    }
    fn ray(id: &str, camera: V3, center: V3, footprint_center_x: f64) -> Source {
        let sight = sub(center, camera);
        let unit: V3 = std::array::from_fn(|i| sight[i] / length(sight));
        let corners = [
            [footprint_center_x - 0.5, 0.0, -2.0],
            [footprint_center_x + 0.5, 0.0, -2.0],
            [footprint_center_x + 0.5, 1.0, -2.0],
            [footprint_center_x - 0.5, 1.0, -2.0],
        ];
        serde_json::from_value(json!({"id":id,"photoID":id,"label":"radiator","epochID":"scan","wallID":"wall",
            "ray":{"originMeters":camera,"directionUnit":unit,"wallIntersectionMeters":center,"wallCorners":corners}})).unwrap()
    }
    #[test]
    fn calibrated_rays_require_overlap_parallax_wall_and_epoch() {
        let sources = || {
            vec![
                ray("a", [-0.8, 0.5, 0.0], [0.0, 0.5, -2.0], 0.0),
                ray("b", [0.9, 0.6, 0.0], [0.05, 0.48, -2.0], 0.1),
            ]
        };
        assert_eq!(resolve(&sources(), &[], &[]).groups, vec![vec!["a", "b"]]);
        let mut different = sources();
        different[1].wall = Some("opposite wall".into());
        assert!(resolve(&different, &[], &[]).groups.is_empty());
        let mut new_scan = sources();
        new_scan[1].epoch = Some("second scan".into());
        assert!(resolve(&new_scan, &[], &[]).reviews.is_empty());
        assert!(resolve(&new_scan, &[], &[]).groups.is_empty());
        let disjoint = [
            ray("a", [-0.8, 0.5, 0.0], [0.0, 0.5, -2.0], 0.0),
            ray("b", [0.9, 0.6, 0.0], [2.0, 0.5, -2.0], 2.0),
        ];
        assert!(resolve(&disjoint, &[], &[]).groups.is_empty());
        let same_view = [
            ray("a", [0.0, 0.5, 0.0], [0.0, 0.5, -2.0], 0.0),
            ray("b", [0.01, 0.5, 0.0], [0.0, 0.5, -2.0], 0.0),
        ];
        let m = resolve(&same_view, &[], &[]);
        assert!(m.groups.is_empty());
        assert_eq!(m.reviews.len(), 1);
    }

    #[test]
    fn two_covisible_radiators_competing_for_a_third_observation_need_review() {
        let mut sources = vec![
            point("left", "one", 0.),
            point("right", "one", 0.26),
            point("new", "two", 0.13),
        ];
        let expected = BTreeSet::from([Pair::new("left", "new"), Pair::new("right", "new")]);
        for _ in 0..3 {
            let m = resolve(&sources, &[], &[]);
            assert!(m.groups.is_empty());
            assert_eq!(m.reviews, expected);
            sources.rotate_left(1);
        }
        let same = Decision {
            pair: Pair::new("left", "new"),
            answer: Answer::Same,
        };
        let m = resolve(&sources, &[same], &[]);
        assert_eq!(m.groups, vec![vec!["left", "new"]]);
        assert!(m.reviews.is_empty());
    }

    #[test]
    fn manual_veto_and_unknown_block_indirect_identity() {
        let sources = [
            point("a", "one", 0.),
            point("b", "two", 0.05),
            point("c", "three", 0.09),
        ];
        let ambiguous = resolve(&sources, &[], &[]);
        assert!(ambiguous.groups.is_empty());
        assert_eq!(ambiguous.reviews.len(), 3);
        let earlier = vec![vec![String::from("a"), String::from("b")]];
        assert_eq!(
            super::resolve(&sources, &[], &[], &earlier).groups,
            vec![vec!["a", "b", "c"]]
        );
        for answer in [Answer::Different, Answer::Unknown] {
            let d = Decision {
                pair: Pair::new("a", "b"),
                answer,
            };
            let m = resolve(&sources, &[d], &[]);
            assert!(m.groups.is_empty());
            assert_eq!(
                m.reviews.contains(&Pair::new("a", "b")),
                answer == Answer::Unknown
            );
        }
    }

    #[test]
    fn stable_openings_win_but_neither_names_nor_different_surface_ids_match() {
        let mut geometry = point("G", "unused", 0.);
        geometry.photo = None;
        geometry.label = Some("window".into());
        geometry.surface = Some("opening".into());
        let mut photo = point("F", "frame", 0.6);
        photo.label = Some("window".into());
        photo.surface = Some("opening".into());
        let mut sources = [geometry, photo];
        assert_eq!(resolve(&sources, &[], &[]).groups, vec![vec!["G", "F"]]);
        sources[1].surface = Some("next".into());
        sources[1].point = sources[0].point;
        assert!(resolve(&sources, &[], &[]).groups.is_empty());
        sources[1].surface = None;
        sources[1].point = None;
        assert!(resolve(&sources, &[], &[]).groups.is_empty());
    }
}

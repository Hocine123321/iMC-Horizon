//! Fluid definitions exported from the pinned game's registry, validated at load.
use crate::fluid::FluidState;
use std::{
    collections::{BTreeMap, HashMap},
    fmt, io,
};

/// Why prepared fluid definitions cannot be loaded.
#[derive(Debug)]
pub enum FluidDefinitionLoadError {
    /// The preparation predates this export.
    Missing,
    /// An entry, property, value or default is malformed.
    Invalid,
}
impl fmt::Display for FluidDefinitionLoadError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "fluid_state_definitions {self:?}: re-run horizon-prepare"
        )
    }
}
impl std::error::Error for FluidDefinitionLoadError {}

/// One world fluid's validated definition and decoded default.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize)]
pub struct FluidDefinition {
    /// Legal serialized values, in property-name order.
    pub properties: Vec<(String, Vec<String>)>,
    /// Decoded once, never reparsed by API queries.
    pub default: FluidState,
}

/// iMC (iOS): the export an older preparation never wrote, rebuilt from vanilla's fluids: each fluid's default state
/// (a flowing fluid at level 1, a source at 8, not falling) and the values its `falling` and `level` properties take.
/// Game files are prepared on a computer and carried to the phone, so ones made before this export existed must keep
/// working; a preparation that has the export is read as always.
#[cfg(any(target_os = "ios", test))]
fn legacy_export(fluids: &[&str]) -> Option<serde_json::Value> {
    use crate::fluid::FluidKind;
    let mut definitions = serde_json::Map::new();
    for &id in fluids {
        let kind = FluidKind::ALL.iter().copied().find(|k| k.name() == id)?;
        let amount = if matches!(kind, FluidKind::FlowingWater | FluidKind::FlowingLava) { 1 } else { 8 };
        let default: serde_json::Value = serde_json::from_str(&FluidState::new(kind, amount, false).to_json().ok()?).ok()?;
        let mut properties = serde_json::Map::new();
        if let Some(values) = default["properties"].as_object() {
            properties.insert("falling".into(), serde_json::json!(["false", "true"]));
            if values.contains_key("level") {
                properties.insert(
                    "level".into(),
                    serde_json::json!((1..=8).map(|i| i.to_string()).collect::<Vec<_>>()),
                );
            }
        }
        definitions.insert(id.to_owned(), serde_json::json!({ "properties": properties, "default": default }));
    }
    Some(serde_json::json!({ "fluid_state_definitions": definitions }))
}

/// Decode the full export against the same registry; never publish a partial table.
pub fn load(
    value: &serde_json::Value,
    fluids: &[&str],
) -> io::Result<HashMap<String, FluidDefinition>> {
    #[cfg(target_os = "ios")]
    if value.get("fluid_state_definitions").is_none()
        && let Some(legacy) = legacy_export(fluids)
    {
        log::warn!("Horizon: these game files predate the fluid export; using vanilla's fluid definitions (prepare them again to silence this)");
        return load_export(&legacy, fluids);
    }
    load_export(value, fluids)
}

fn load_export(
    value: &serde_json::Value,
    fluids: &[&str],
) -> io::Result<HashMap<String, FluidDefinition>> {
    #[derive(serde::Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Export {
        properties: BTreeMap<String, Vec<String>>,
        default: serde_json::Value,
    }
    let invalid = || {
        io::Error::new(
            io::ErrorKind::InvalidData,
            FluidDefinitionLoadError::Invalid,
        )
    };
    let entries = value
        .get("fluid_state_definitions")
        .ok_or_else(|| {
            io::Error::new(
                io::ErrorKind::InvalidData,
                FluidDefinitionLoadError::Missing,
            )
        })?
        .as_object()
        .ok_or_else(invalid)?;
    if entries.len() != fluids.len() {
        return Err(invalid());
    }
    fluids
        .iter()
        .map(|&id| {
            let export: Export =
                serde_json::from_value(entries.get(id).ok_or_else(invalid)?.clone())
                    .map_err(|_| invalid())?;
            let default = decode_exact(&export.default).ok_or_else(invalid)?;
            if default.kind().name() != id {
                return Err(invalid());
            }
            let defaults = export
                .default
                .get("properties")
                .and_then(serde_json::Value::as_object);
            if defaults.map_or(0, |p| p.len()) != export.properties.len() {
                return Err(invalid());
            }
            for (name, values) in &export.properties {
                if values.is_empty()
                    || values
                        .iter()
                        .enumerate()
                        .any(|(i, v)| values[..i].contains(v))
                    || !defaults
                        .and_then(|p| p.get(name))
                        .and_then(serde_json::Value::as_str)
                        .is_some_and(|v| values.iter().any(|allowed| allowed == v))
                {
                    return Err(invalid());
                }
                for value in values {
                    let mut candidate = export.default.clone();
                    candidate["properties"][name] = value.clone().into();
                    decode_exact(&candidate).ok_or_else(invalid)?;
                }
            }
            Ok((
                id.to_owned(),
                FluidDefinition {
                    properties: export.properties.into_iter().collect(),
                    default,
                },
            ))
        })
        .collect()
}

// The engine codec is lenient; preparation metadata must roundtrip exactly.
fn decode_exact(value: &serde_json::Value) -> Option<FluidState> {
    let state = FluidState::from_json(&value.to_string()).ok()?;
    let canonical: serde_json::Value = serde_json::from_str(&state.to_json().ok()?).ok()?;
    (canonical == *value).then_some(state)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn the_rebuilt_export_for_older_preparations_is_accepted() {
        let fluids: Vec<&str> = crate::fluid::FluidKind::ALL.iter().map(|k| k.name()).collect();
        let legacy = legacy_export(&fluids).expect("vanilla's fluids rebuild");
        let definitions = load_export(&legacy, &fluids).expect("the rebuilt export passes the same checks");
        assert_eq!(definitions.len(), fluids.len());
        assert!(definitions["minecraft:water"].default.is_source());
        assert!(!definitions["minecraft:flowing_water"].default.is_source());
    }
    #[test]
    fn defaults_are_exact_and_errors_are_typed() {
        // 26.4's water (FlowingFluid.createFluidStateDefinition, makeDefaultState).
        let levels = (1..=8).map(|l| l.to_string()).collect::<Vec<_>>();
        let mut value = serde_json::json!({"fluid_state_definitions":{"minecraft:water":{"properties":{"level":levels,"source":["true","false"]},"default":{"id":"minecraft:water","properties":{"level":"8","source":"true"}}}}});
        let definitions = load(&value, &["minecraft:water"]).unwrap();
        assert!(definitions["minecraft:water"].default.is_source());
        assert!(!definitions["minecraft:water"].default.falling());
        let cached = postcard::to_allocvec(&definitions).unwrap();
        let restored: HashMap<String, FluidDefinition> = postcard::from_bytes(&cached).unwrap();
        assert_eq!(
            restored["minecraft:water"].default,
            definitions["minecraft:water"].default
        );
        assert_eq!(
            restored["minecraft:water"].properties,
            definitions["minecraft:water"].properties
        );
        for properties in [
            serde_json::json!({"level": levels, "source": []}),
            serde_json::json!({"level": levels, "source": ["true", "true"]}),
            serde_json::json!({"level": levels, "source": ["true", "bad"]}),
            serde_json::json!({"level": ["8", "9"], "source": ["true", "false"]}),
        ] {
            let mut malformed = value.clone();
            malformed["fluid_state_definitions"]["minecraft:water"]["properties"] = properties;
            assert!(load(&malformed, &["minecraft:water"]).is_err());
        }
        assert!(load(&value, &["minecraft:lava"]).is_err());
        for malformed in [
            serde_json::json!({"id":"water","properties":{"level":"8","source":"true"}}),
            serde_json::json!({"id":"minecraft:water","properties":{"level":"8","source":"bad"}}),
            serde_json::json!({"id":"minecraft:lava","properties":{"level":"8","source":"true"}}),
        ] {
            value["fluid_state_definitions"]["minecraft:water"]["default"] = malformed;
            let error = load(&value, &["minecraft:water"]).unwrap_err();
            assert!(matches!(
                error
                    .get_ref()
                    .and_then(|e| e.downcast_ref::<FluidDefinitionLoadError>()),
                Some(FluidDefinitionLoadError::Invalid)
            ));
        }
        let error = load(&serde_json::json!({}), &[]).unwrap_err();
        assert!(matches!(
            error
                .get_ref()
                .and_then(|e| e.downcast_ref::<FluidDefinitionLoadError>()),
            Some(FluidDefinitionLoadError::Missing)
        ));
    }
}

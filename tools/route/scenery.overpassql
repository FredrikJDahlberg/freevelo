[out:json][timeout:180][bbox:46.455,10.355,46.545,10.470];
(
  way[building];
  relation[building];
  way[natural~"^(wood|scrub|scree|bare_rock)$"];
  relation[natural~"^(wood|scrub|scree|bare_rock)$"];
  way[landuse=forest];
  relation[landuse=forest];
  node[name~"^Tornante [0-9]+$"];
);
out geom;

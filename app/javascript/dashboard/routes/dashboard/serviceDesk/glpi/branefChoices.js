const retired = row =>
  /\b(?:PGLS|PGSL)\b/i.test(row.name) ||
  /\b(?:PGLS|PGSL)\b/i.test(row.completename);

// Only filter choices. Historical tickets keep their original entity and title.
export function operationalChoices(data) {
  if (!data.branef_workspace || !Array.isArray(data.entities)) return data;
  const entities = data.entities.filter(row => !retired(row));
  const allowed = new Set(entities.map(row => String(row.id)));
  const result = { ...data, entities };
  if (Array.isArray(data.categories)) {
    result.categories = data.categories.filter(
      row => allowed.has(String(row.entity_id)) && !retired(row)
    );
  }
  return result;
}

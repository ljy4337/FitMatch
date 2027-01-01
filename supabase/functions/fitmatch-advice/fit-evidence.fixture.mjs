export function fixtureID(value) {
  return '10000000-0000-4000-8000-' + String(value).padStart(12, '0')
}

export const fixtureMeasurements = {
  chest: ['chest_width', 'chest_pit_to_pit', 'FLAT_WIDTH'],
  shoulder: ['shoulder_width', 'shoulder_seam_to_seam', 'FLAT_WIDTH'],
  back: ['back_length', 'back_neck_to_hem', 'LENGTH'],
  waist: ['waist_width', 'waist_edge_to_edge', 'FLAT_WIDTH'],
  hip: ['hip_width', 'hip_at_widest', 'FLAT_WIDTH'],
  front: ['front_length', 'front_neck_to_hem', 'LENGTH'],
  sleeve: ['sleeve_length', 'sleeve_shoulder_seam_to_cuff', 'LENGTH'],
  raglan: ['sleeve_raglan_length', 'sleeve_raglan_neck_to_cuff', 'LENGTH'],
  inseam: ['inseam', 'crotch_to_inner_hem', 'LENGTH'],
  outseam: ['outseam', 'waist_to_outer_hem', 'LENGTH'],
}

export function fixtureMeasurement(axis, value, fields = {}) {
  const [code, basis, representation] = fixtureMeasurements[axis]
  return { code, basis, representation, value, unit: 'cm', component: 'main', provenance: 'canonical', ...fields }
}

export function fixtureGarment(id, rows, props = {}) {
  return {
    id: fixtureID(id), name: '비교 기준 의류', size: '3XL', comfort: 'good', fit: 'regular',
    subtype: 'puffer_jacket', category: 'outerwear', audience: 'UNISEX',
    normalized_measurements: rows, ...props,
  }
}

export function seamlessDownSnapshot() {
  const sizes = [
    ['S', 60, 55, 64.5], ['M', 63, 56.5, 66.5], ['L', 66, 58, 68.5], ['XL', 70, 60, 71.5],
    ['XXL', 74, 62, 72.5], ['3XL', 78, 64, 73.5], ['4XL', 82, 66, 74.5],
  ].map(([label, chest, shoulder, back], i) => {
    const measurements = [
      fixtureMeasurement('chest', chest), fixtureMeasurement('shoulder', shoulder), fixtureMeasurement('back', back),
    ]
    return { id: fixtureID(i + 10), label, stock: 'available', normalized_measurements: measurements,
      original_measurements: measurements.map(row => ({ key: row.code, value: row.value, unit: row.unit })) }
  })
  return {
    request_id: fixtureID(1), product_id: fixtureID(2), variant_id: fixtureID(3), owner_id: fixtureID(4),
    requested_group: null, group_code: 'B', applicability: 'apparel',
    input_version: '6'.repeat(64), source: 'uniqlo', product_name: '심리스 다운 재킷',
    source_url: 'https://example.test/product/should-not-reach-model',
    classification: { category_code: 'outerwear', garment_type_code: 'comparison_group_outerwear',
      detailed_garment_type_code: 'puffer_jacket', audience_code: 'UNISEX', product_structure_code: 'SINGLE' },
    product_attributes: {}, blocked: [], sizes,
    garments: [fixtureGarment(100, [
      fixtureMeasurement('chest', 75), fixtureMeasurement('shoulder', 53), fixtureMeasurement('back', 76),
    ])],
  }
}

// Regresiones herméticas: solo el constructor puro usado por verify-dashboard.
// No se importa el verificador, staging-env, Auth ni clientes de red/BD.
import test from 'node:test';
import assert from 'node:assert/strict';
import { dashboardSalesQueries } from '../staging/lib/dashboard-period.mjs';

const BRANCH_A1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
// Reloj piloto fijo: 2026-12-16. Los offsets prueban día UTC, no día local.
const days = [
  {
    name: 'pasado',
    now: '2026-12-14T23:30:00-02:00',
    start: '2026-12-15T00:00:00.000Z',
    end: '2026-12-16T00:00:00.000Z',
  },
  {
    name: 'presente',
    now: '2026-12-16T12:34:56.789Z',
    start: '2026-12-16T00:00:00.000Z',
    end: '2026-12-17T00:00:00.000Z',
  },
  {
    name: 'futuro',
    now: '2026-12-18T01:30:00+02:00',
    start: '2026-12-17T00:00:00.000Z',
    end: '2026-12-18T00:00:00.000Z',
  },
];
const options = {
  sales: {
    select: 'id,total_minor,total_currency,status,created_at,branch_id',
    order: 'created_at.asc',
    limit: '100',
  },
  branchSales: {
    select: 'id,total_minor,total_currency,status',
    branch_id: 'eq.' + BRANCH_A1,
  },
  page1: { select: 'id', order: 'id.asc', limit: '2', offset: '0' },
  page2: { select: 'id', order: 'id.asc', limit: '2', offset: '2' },
};

function serializedParams(query) {
  // Misma construcción que get() en el verificador; incluye encode/decode real.
  return new URLSearchParams(new URLSearchParams(query).toString());
}

function includesTimestamp(params, timestamp) {
  // Evaluación local de los operadores recibidos, no simulación de una API real.
  // El fallback permite detectar la regresión original (solo created_at=lt...).
  const conjunction = params.get('and');
  if (conjunction !== null) {
    assert.ok(conjunction.startsWith('(') && conjunction.endsWith(')'));
  }
  const filters = conjunction === null
    ? ['created_at.' + params.get('created_at')]
    : conjunction.slice(1, -1).split(',');
  return filters.every((filter) => {
    const match = /^created_at\.(gte|lt)\.(.+)$/.exec(filter);
    assert.ok(match, 'filtro temporal válido: ' + filter);
    const bound = Date.parse(match[2]);
    assert.ok(Number.isFinite(bound), 'límite ISO válido');
    return match[1] === 'gte' ? timestamp >= bound : timestamp < bound;
  });
}

for (const day of days) {
  for (const [name, preservedOptions] of Object.entries(options)) {
    test(`${day.name}/${name}: query conserva ambos límites, sucursal y paginación`, () => {
      const queries = dashboardSalesQueries(new Date(day.now), BRANCH_A1);
      assert.deepEqual(Object.keys(queries), Object.keys(options));
      const params = serializedParams(queries[name]);
      const expected = `(created_at.gte.${day.start},created_at.lt.${day.end})`;
      assert.deepEqual(params.getAll('and'), [expected]);
      assert.equal(params.has('created_at'), false, 'sin clave temporal sobrescribible');
      assert.deepEqual(Object.fromEntries(params), { ...preservedOptions, and: expected });
    });

    test(`${day.name}/${name}: inicio incluido, fin excluido y filas fuera rechazadas`, () => {
      const params = serializedParams(dashboardSalesQueries(new Date(day.now), BRANCH_A1)[name]);
      const start = Date.parse(day.start);
      const end = Date.parse(day.end);
      const rows = [
        { id: 'antes', timestamp: start - 1 },
        { id: 'inicio', timestamp: start },
        { id: 'interior', timestamp: start + 12 * 60 * 60 * 1000 },
        { id: 'ultimo-ms', timestamp: end - 1 },
        { id: 'fin', timestamp: end },
        { id: 'despues', timestamp: end + 1 },
      ];
      assert.equal(includesTimestamp(params, end), false, 'fin exacto excluido');
      assert.equal(includesTimestamp(params, start), true, 'inicio exacto incluido');
      assert.deepEqual(
        rows.filter((row) => includesTimestamp(params, row.timestamp)).map((row) => row.id),
        ['inicio', 'interior', 'ultimo-ms'],
      );
    });
  }
}

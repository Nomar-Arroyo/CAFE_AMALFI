export function dashboardSalesQueries(now, branchId) {
  const start = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const end = new Date(start.getTime() + 24 * 60 * 60 * 1000);
  // AND prevents the lower bound from being overwritten during serialization.
  const period = { and: `(created_at.gte.${start.toISOString()},created_at.lt.${end.toISOString()})` };

  return {
    sales: {
      select: 'id,total_minor,total_currency,status,created_at,branch_id',
      ...period,
      order: 'created_at.asc',
      limit: '100',
    },
    branchSales: {
      select: 'id,total_minor,total_currency,status',
      branch_id: 'eq.' + branchId,
      ...period,
    },
    page1: { select: 'id', ...period, order: 'id.asc', limit: '2', offset: '0' },
    page2: { select: 'id', ...period, order: 'id.asc', limit: '2', offset: '2' },
  };
}

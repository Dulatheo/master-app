const columns = 'id,name';
const promotionColumns = `id,name,kind`;

function examples(db: any, input: any, req: any, escape: (s: string) => string, master: boolean) {
  // ruleid: masterapp-sql-interpolated-value
  db.query(`SELECT * FROM clients WHERE name = '${input.name}'`);
  // ruleid: masterapp-sql-interpolated-value
  db.query(`DELETE FROM clients WHERE id = ${req.params.id}`);
  // ruleid: masterapp-sql-interpolated-value
  db.query(`UPDATE clients SET note = '${escape(input.note)}' WHERE id = $1`, [input.id]);
  const name = req.body.name;
  // ruleid: masterapp-sql-interpolated-identifier
  db.query(`SELECT * FROM clients WHERE name = '${name}'`);
  // ok: masterapp-sql-interpolated-identifier
  db.query(`SELECT ${columns} FROM clients WHERE master_id = $1`, [input.masterId]);
  // ok: masterapp-sql-interpolated-identifier
  db.query(`SELECT ${promotionColumns} FROM promotions WHERE master_id = $1`, [input.masterId]);
  const where = `master_id = $1`;
  // ok: masterapp-sql-interpolated-identifier
  db.query(`SELECT id FROM clients WHERE ${where}`, [input.masterId]);
  const table = master ? `masters` : `customers`;
  // ok: masterapp-sql-interpolated-identifier
  db.query(`SELECT id FROM ${table} WHERE id = $1`, [input.id]);
  // ok: masterapp-sql-interpolated-value
  db.query(`SELECT ${columns} FROM clients WHERE master_id = $1`, [input.masterId]);
  // ok: masterapp-sql-interpolated-value
  console.log(`Selected ${input.count} clients`);
}

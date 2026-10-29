const columns = 'id,name';

async function examples(client: any, input: any, req: any) {
  // ok: masterapp-sql-interpolated-value
  await client.query(`SELECT ${columns} FROM clients WHERE master_id=$1`, [input.masterId]);
  // ruleid: masterapp-sql-interpolated-value
  await client.query(`SELECT id FROM clients WHERE name='${input.name}'`);
  // ruleid: masterapp-sql-interpolated-value
  const sql = `DELETE FROM clients WHERE id=${req.params.id}`;
  // ruleid: masterapp-sql-interpolated-value
  await client.query(`UPDATE clients SET note=${escape(input.note)} WHERE master_id=$1`, [1]);
  // ok: masterapp-sql-interpolated-value
  const message = `Updated ${input.name}`;
  return sql + message;
}

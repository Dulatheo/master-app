import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { Pool } from 'pg';
import { configuration } from '../src/config';

test('existing workplaces migrate with breaks, per-day hours and historical snapshots', async () => {
  const pool = new Pool({ connectionString: configuration().databaseUrl });
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const db = await pool.connect();
  try {
    await db.query(`CREATE SCHEMA ${schema}`);
    await db.query(`SET search_path=${schema},public`);
    for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql') && f < '009').sort()) await db.query(await readFile(`migrations/${file}`, 'utf8'));
    const id = randomUUID();
    await db.query('INSERT INTO masters(id,phone,profile,profile_complete) VALUES($1,$2,$3,true)', [id, '+77000000999', JSON.stringify({city:'Алматы',address:'Адрес А',hours:{weekdays:[0,1,2],start:540,end:1080,breakStart:780,breakEnd:840,days:[{weekday:1,start:900,end:1140},{weekday:2,start:600,end:810}]}})]);
    const clientId=randomUUID(), eventId=randomUUID();
    await db.query('INSERT INTO clients(master_id,id,name,phone,note) VALUES($1,$2,$3,$4,$5)',[id,clientId,'Past client','+77000000888','']);
    await db.query("INSERT INTO calendar_events(master_id,id,kind,client_id,starts_at,ends_at) VALUES($1,$2,'booking',$3,now()-interval '2 days',now()-interval '2 days'+interval '1 hour')",[id,eventId,clientId]);
    await db.query(await readFile('migrations/009_workplaces.sql','utf8'));
    assert.equal((await db.query('SELECT workplace FROM calendar_events WHERE id=$1',[eventId])).rows[0].workplace.address,'Адрес А');
    const p = (await db.query('SELECT profile FROM masters WHERE id=$1',[id])).rows[0].profile;
    assert.equal(p.workplaces.length,1);
    assert.equal(p.defaultWorkplaceId,p.workplaces[0].id);
    assert.deepEqual(p.workIntervals.map((i:any)=>[i.weekday,i.start,i.end]).sort(),[[0,540,780],[0,840,1080],[1,900,1140],[2,600,780]].sort());
    assert.ok(p.workIntervals.every((i:any)=>i.workplaceId===p.defaultWorkplaceId));
  } finally {
    await db.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    db.release(); await pool.end();
  }
});

import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { Pool } from 'pg';
import { configuration } from '../src/config';

test('service colors backfill catalogs and booking snapshots, preserving explicit colors', async () => {
  const pool = new Pool({ connectionString: configuration().databaseUrl });
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const db = await pool.connect();
  try {
    await db.query(`CREATE SCHEMA ${schema}`);
    await db.query(`SET search_path=${schema},public`);
    for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql') && f < '010').sort()) await db.query(await readFile(`migrations/${file}`, 'utf8'));
    const id = randomUUID(), clientId = randomUUID(), eventId = randomUUID();
    const services = [
      { id: 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa', name: 'Hair', minutes: 30, priceMinor: 500000 },
      { id: 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb', name: 'Nails', minutes: 60, priceMinor: 700000, color: '#2563EB' },
    ];
    await db.query('INSERT INTO masters(id,phone,profile) VALUES($1,$2,$3)', [id, '+77000000999', JSON.stringify({ services })]);
    await db.query('INSERT INTO clients(master_id,id,name,phone,note) VALUES($1,$2,$3,$4,$5)', [id, clientId, 'Client', '+77000000888', '']);
    const snapshots = services.map(({ color, ...service }: any) => service);
    snapshots.push({ id: 'cccccccc-cccc-4ccc-cccc-cccccccccccc', name: 'Deleted service', minutes: 30, priceMinor: 200000 });
    await db.query("INSERT INTO calendar_events(master_id,id,kind,client_id,starts_at,ends_at,services) VALUES($1,$2,'booking',$3,now(),now()+interval '2 hours',$4)", [id, eventId, clientId, JSON.stringify(snapshots)]);
    await db.query(await readFile('migrations/010_service_colors.sql', 'utf8'));
    const catalog = (await db.query('SELECT profile FROM masters WHERE id=$1', [id])).rows[0].profile.services;
    const booked = (await db.query('SELECT services FROM calendar_events WHERE id=$1', [eventId])).rows[0].services;
    assert.deepEqual(catalog.map((s: any) => s.color), ['#7C3AED', '#2563EB']);
    assert.deepEqual(booked.map((s: any) => s.color), ['#7C3AED', '#2563EB', '#B45309']);
    assert.equal(booked[0].priceMinor, 500000);
    assert.equal(booked[1].name, 'Nails');
  } finally {
    await db.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    db.release(); await pool.end();
  }
});

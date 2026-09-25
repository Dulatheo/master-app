import { Inject, Injectable, OnModuleDestroy, Optional } from '@nestjs/common';
import { Pool, PoolClient, PoolConfig } from 'pg';
import { configuration } from './config';

@Injectable()
export class Database implements OnModuleDestroy {
  readonly pool: Pool;
  constructor(@Optional() @Inject('DATABASE_OPTIONS') options?: PoolConfig) {
    this.pool = new Pool({ connectionString: configuration().databaseUrl, max: 10, ...options });
  }
  async transaction<T>(work: (client: PoolClient) => Promise<T>): Promise<T> {
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      const result = await work(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      await client.query('ROLLBACK');
      throw error;
    } finally { client.release(); }
  }
  async onModuleDestroy() { await this.pool.end(); }
}

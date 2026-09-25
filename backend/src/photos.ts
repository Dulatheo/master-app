import { BadRequestException, ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { PoolClient } from 'pg';
import sharp from 'sharp';
import { z } from 'zod';
import { digest } from './auth';
import { Database } from './database';
import { photosSchema } from './schemas';

type Photos = z.infer<typeof photosSchema>;
type PreparedPhoto = { id: string; sourceHash?: string; image?: Buffer };

@Injectable()
export class PhotoService {
  constructor(private readonly db: Database) {}

  async prepare(photos: Photos): Promise<PreparedPhoto[]> {
    const result: PreparedPhoto[] = [];
    // Process at most seven bounded images sequentially, outside the DB lock.
    for (const photo of [...(photos.avatar ? [photos.avatar] : []), ...photos.portfolio]) {
      if (photo.data === undefined) { result.push({ id: photo.id }); continue; }
      const input = Buffer.from(photo.data, 'base64');
      if (!input.length || input.length > 1_048_576 || input.toString('base64') !== photo.data) {
        throw new BadRequestException('Фото должно быть JPEG или PNG размером не более 1 МБ.');
      }
      try {
        const image = sharp(input, { limitInputPixels: 20_000_000, failOn: 'warning' });
        const metadata = await image.metadata();
        if (!['jpeg', 'png'].includes(metadata.format ?? '') || (metadata.pages ?? 1) !== 1) throw new Error('Unsupported image');
        const normalized = await image.rotate().resize({ width: 1600, height: 1600, fit: 'inside', withoutEnlargement: true })
          .flatten({ background: '#ffffff' }).jpeg({ quality: 80 }).toBuffer();
        if (normalized.length > 1_048_576) throw new Error('Image too large');
        // Re-encoding deliberately strips EXIF/GPS and other original metadata.
        result.push({ id: photo.id, sourceHash: digest(photo.data), image: normalized });
      } catch { throw new BadRequestException('Не удалось прочитать фото. Выберите другое изображение JPEG или PNG.'); }
    }
    return result;
  }

  async save(client: PoolClient, masterId: string, photos: Photos, prepared: PreparedPhoto[]) {
    for (const photo of prepared) {
      const existing = (await client.query('SELECT source_hash FROM profile_photos WHERE master_id=$1 AND id=$2', [masterId, photo.id])).rows[0];
      if (existing) {
        if (photo.sourceHash && existing.source_hash !== photo.sourceHash) throw new ConflictException('Для замены фото нужен новый идентификатор.');
      } else {
        if (!photo.image) throw new ConflictException('Фото больше недоступно. Обновите профиль и выберите его заново.');
        await client.query('INSERT INTO profile_photos(master_id,id,source_hash,image) VALUES($1,$2,$3,$4)', [masterId, photo.id, photo.sourceHash, photo.image]);
      }
    }
    await client.query('DELETE FROM profile_photos WHERE master_id=$1 AND NOT(id = ANY($2::uuid[]))', [masterId, prepared.map(photo => photo.id)]);
    return { avatar: photos.avatar ? { id: photos.avatar.id } : null, portfolio: photos.portfolio.map(photo => ({ id: photo.id, ...(photo.category ? { category: photo.category } : {}) })) };
  }

  async get(masterId: string, id: string) {
    z.string().uuid().parse(id);
    const photo = (await this.db.pool.query('SELECT image FROM profile_photos WHERE master_id=$1 AND id=$2', [masterId, id])).rows[0];
    if (!photo) throw new NotFoundException('Фото не найдено.');
    return photo.image as Buffer;
  }
}

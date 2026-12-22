import { ExpressionBuilder, sql } from 'kysely';
import { AssetVisibility } from 'src/enum.js';
import { DB } from 'src/schema/index.js';

const stillsOfMotionPart = (eb: ExpressionBuilder<DB, 'asset'>) =>
  eb
    .selectFrom('asset as motion_still')
    .select('motion_still.id')
    .whereRef('motion_still.livePhotoVideoId', '=', 'asset.id');

export const isLivePhotoMotionPart = (eb: ExpressionBuilder<DB, 'asset'>) => eb.exists(stillsOfMotionPart(eb));

export const isNotLockedMotionPart = (eb: ExpressionBuilder<DB, 'asset'>) =>
  eb.or([eb('asset.visibility', '!=', sql.lit(AssetVisibility.Locked)), eb.not(isLivePhotoMotionPart(eb))]);

export const isSafetyNet = (eb: ExpressionBuilder<DB, 'asset'>) =>
  eb.and([eb('asset.visibility', '=', sql.lit(AssetVisibility.Hidden)), eb.not(isLivePhotoMotionPart(eb))]);

export const isOutsideSafetyNetExceptOf = (ownerId?: string) => (eb: ExpressionBuilder<DB, 'asset'>) =>
  ownerId ? eb.or([eb('asset.ownerId', '=', ownerId), eb.not(isSafetyNet(eb))]) : eb.not(isSafetyNet(eb));

export const isMotionPartOfTimelineStill = (eb: ExpressionBuilder<DB, 'asset'>) =>
  eb.exists(
    stillsOfMotionPart(eb)
      .where('motion_still.visibility', '=', sql.lit(AssetVisibility.Timeline))
      .where('motion_still.deletedAt', 'is', null),
  );

export const motionPartVisibility = (...linked: Array<{ visibility: AssetVisibility }>) =>
  linked.some(({ visibility }) => visibility === AssetVisibility.Locked)
    ? AssetVisibility.Locked
    : AssetVisibility.Hidden;

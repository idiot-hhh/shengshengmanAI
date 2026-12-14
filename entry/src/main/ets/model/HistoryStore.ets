import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { groupKey } from './PracticeHistory';
import type { PracticeEntry, PracticeSummary } from './PracticeHistory';
import type { DailyPlan } from './DailyPlan';

export interface HistoryPageData {
  rows: PracticeSummary[];
  total: number;
  days: number;
  durationMs: number;
}

const TABLE = 'CREATE TABLE IF NOT EXISTS practice_v1 (' +
  'id TEXT PRIMARY KEY, at_ms INTEGER NOT NULL, day_local TEXT NOT NULL, imported INTEGER NOT NULL, ' +
  'duration_ms INTEGER NOT NULL, series TEXT NOT NULL, summary TEXT NOT NULL, detail TEXT NOT NULL)';

export class HistoryStore {
  private opening?: Promise<relationalStore.RdbStore>;

  private async open(context: common.UIAbilityContext): Promise<relationalStore.RdbStore> {
    const config: relationalStore.StoreConfig = {
      name: 'vocal_practice.db', securityLevel: relationalStore.SecurityLevel.S2, encrypt: true
    };
    const db = await relationalStore.getRdbStore(context, config);
    await db.executeSql(TABLE);
    await db.executeSql('CREATE TABLE IF NOT EXISTS daily_v1 (slot INTEGER PRIMARY KEY,day TEXT,payload TEXT)');
    await db.executeSql('CREATE INDEX IF NOT EXISTS practice_recent ON practice_v1(imported,at_ms DESC,id DESC)');
    return db;
  }

  private database(context: common.UIAbilityContext): Promise<relationalStore.RdbStore> {
    if (!this.opening) {
      this.opening = this.open(context).catch((error: Error) => {
        this.opening = undefined;
        throw error;
      });
    }
    return this.opening;
  }

  async save(context: common.UIAbilityContext, entry: PracticeEntry): Promise<void> {
    const item = entry.summary;
    const date = new Date(item.atMs);
    const day = date.getFullYear() + '-' + (date.getMonth() + 1) + '-' + date.getDate();
    // Snapshot the small report before awaiting I/O. No PCM, URI or waveform enters the database.
    const args: relationalStore.ValueType[] = [item.id, item.atMs, day, item.imported ? 1 : 0,
      item.durationMs, groupKey(entry), JSON.stringify(item), JSON.stringify(entry)];
    const db = await this.database(context);
    await db.executeSql('INSERT OR IGNORE INTO practice_v1 ' +
      '(id,at_ms,day_local,imported,duration_ms,series,summary,detail) VALUES(?,?,?,?,?,?,?,?)', args);
  }

  private async summaries(db: relationalStore.RdbStore, sql: string,
    args: relationalStore.ValueType[]): Promise<PracticeSummary[]> {
    const cursor = await db.querySql(sql, args);
    const list: PracticeSummary[] = [];
    try {
      while (cursor.goToNextRow()) {
        list.push(JSON.parse(cursor.getString(0)) as PracticeSummary);
      }
      return list;
    } finally {
      cursor.close();
    }
  }

  async page(context: common.UIAbilityContext, imported: boolean, offset: number): Promise<HistoryPageData> {
    const db = await this.database(context);
    const source = imported ? 1 : 0;
    const page: HistoryPageData = { rows: [], total: 0, days: 0, durationMs: 0 };
    const cursor = await db.querySql('SELECT COUNT(*),COUNT(DISTINCT day_local),COALESCE(SUM(duration_ms),0) ' +
      'FROM practice_v1 WHERE imported=?', [source]);
    try {
      if (cursor.goToNextRow()) {
        page.total = cursor.getLong(0);
        page.days = cursor.getLong(1);
        page.durationMs = cursor.getLong(2);
      }
    } finally {
      cursor.close();
    }
    page.rows = await this.summaries(db, 'SELECT summary FROM practice_v1 WHERE imported=? ' +
      'ORDER BY at_ms DESC,id DESC LIMIT 20 OFFSET ?', [source, offset]);
    return page;
  }

  async trend(context: common.UIAbilityContext, id: string): Promise<PracticeSummary[]> {
    const db = await this.database(context);
    const latest = await this.summaries(db, 'SELECT t.summary FROM practice_v1 t JOIN practice_v1 selected ' +
      'ON t.imported=selected.imported AND t.series=selected.series WHERE selected.id=? ' +
      'ORDER BY t.at_ms DESC,t.id DESC LIMIT 12', [id]);
    return latest.reverse();
  }

  async load(context: common.UIAbilityContext, id: string): Promise<PracticeEntry | undefined> {
    const db = await this.database(context);
    const cursor = await db.querySql('SELECT detail FROM practice_v1 WHERE id=?', [id]);
    try {
      return cursor.goToNextRow() ? JSON.parse(cursor.getString(0)) as PracticeEntry : undefined;
    } finally {
      cursor.close();
    }
  }

  async recent(context: common.UIAbilityContext, now: number): Promise<PracticeEntry[]> {
    const db = await this.database(context);
    const cursor = await db.querySql('SELECT detail FROM practice_v1 WHERE imported=0 AND at_ms BETWEEN ? AND ? ' +
      'ORDER BY at_ms DESC,id DESC LIMIT 30', [now - 30 * 86400000, now]);
    const entries: PracticeEntry[] = [];
    try {
      while (cursor.goToNextRow()) {
        entries.push(JSON.parse(cursor.getString(0)) as PracticeEntry);
      }
      return entries;
    } finally {
      cursor.close();
    }
  }

  async today(context: common.UIAbilityContext, day: string): Promise<PracticeSummary[]> {
    return this.summaries(await this.database(context),
      'SELECT summary FROM practice_v1 WHERE imported=0 AND day_local=?', [day]);
  }

  async allPractice(context: common.UIAbilityContext): Promise<PracticeSummary[]> {
    return this.summaries(await this.database(context), 'SELECT summary FROM practice_v1 WHERE imported=0', []);
  }

  async savedPlan(context: common.UIAbilityContext, day: string): Promise<DailyPlan | undefined> {
    const db = await this.database(context);
    const cur = await db.querySql('SELECT payload FROM daily_v1 WHERE day=?', [day]);
    try {
      return cur.goToNextRow() ? JSON.parse(cur.getString(0)) as DailyPlan : undefined;
    } finally {
      cur.close();
    }
  }

  async savePlan(context: common.UIAbilityContext, plan: DailyPlan): Promise<void> {
    const db = await this.database(context);
    await db.executeSql('INSERT OR REPLACE INTO daily_v1(slot,day,payload) VALUES(1,?,?)',
      [plan.day, JSON.stringify(plan)]);
  }

  async remove(context: common.UIAbilityContext, id: string): Promise<void> {
    const db = await this.database(context);
    await db.executeSql('DELETE FROM daily_v1 WHERE instr(payload,?)>0', [JSON.stringify(id)]);
    await db.executeSql('DELETE FROM practice_v1 WHERE id=?', [id]);
  }
}

export const practiceHistory = new HistoryStore();

final class Migration {
  const Migration(
    this.version,
    this.name,
    this.sql, {
    this.rebuildsTables = false,
  });
  final int version;
  final String name;
  final String sql;
  final bool rebuildsTables;
}

const initialMigrations = [
  Migration(1, 'initial_infrastructure', '''
CREATE TABLE settings (
  key TEXT PRIMARY KEY CHECK (key IN ('destination', 'engine.ytDlp',
    'engine.ffmpeg', 'engine.ffprobe', 'engine.deno', 'engineDirectory')),
  value TEXT NOT NULL CHECK (length(value) > 0)
) STRICT;
CREATE TABLE videos (
  youtube_id TEXT PRIMARY KEY CHECK (length(trim(youtube_id)) > 0),
  title TEXT, channel TEXT,
  duration_ms INTEGER CHECK (duration_ms >= 0)
) STRICT;
CREATE TABLE playlists (
  playlist_id TEXT PRIMARY KEY CHECK (length(trim(playlist_id)) > 0),
  title TEXT
) STRICT;
CREATE TABLE playlist_items (
  playlist_id TEXT NOT NULL REFERENCES playlists ON DELETE CASCADE,
  position INTEGER NOT NULL CHECK (position > 0),
  youtube_id TEXT NOT NULL REFERENCES videos,
  PRIMARY KEY (playlist_id, position)
) STRICT;
CREATE INDEX playlist_items_video ON playlist_items(youtube_id);

CREATE TABLE jobs (
  id INTEGER PRIMARY KEY,
  youtube_id TEXT NOT NULL REFERENCES videos,
  playlist_id TEXT REFERENCES playlists,
  position INTEGER,
  output_profile TEXT NOT NULL CHECK (length(output_profile) > 0),
  output_format TEXT NOT NULL CHECK (output_format IN ('mp4', 'mp3')),
  quality TEXT NOT NULL CHECK (length(quality) > 0),
  destination TEXT NOT NULL CHECK (length(destination) > 0),
  destination_key TEXT NOT NULL CHECK (length(destination_key) > 0),
  status TEXT NOT NULL CHECK (status IN (
    'queued', 'querying', 'downloading', 'merging', 'converting', 'validating',
    'paused', 'interrupted', 'succeeded', 'failed', 'cancelled', 'unavailable')),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL CHECK (updated_at >= created_at),
  CHECK ((playlist_id IS NULL) = (position IS NULL)),
  CHECK (position > 0)
) STRICT;
CREATE UNIQUE INDEX jobs_active_identity ON jobs(youtube_id, output_profile, destination_key)
  WHERE status IN ('queued', 'querying', 'downloading', 'merging', 'converting',
                   'validating', 'paused', 'interrupted');
CREATE INDEX jobs_status_created ON jobs(status, created_at);
CREATE INDEX jobs_video ON jobs(youtube_id);
CREATE INDEX jobs_playlist ON jobs(playlist_id, position);

CREATE TABLE job_attempts (
  id INTEGER PRIMARY KEY,
  job_id INTEGER NOT NULL REFERENCES jobs ON DELETE CASCADE,
  number INTEGER NOT NULL CHECK (number > 0),
  status TEXT NOT NULL CHECK (status IN
    ('downloading', 'succeeded', 'failed', 'cancelled', 'unavailable', 'interrupted')),
  started_at INTEGER NOT NULL,
  ended_at INTEGER CHECK (ended_at >= started_at),
  CHECK ((status = 'downloading') = (ended_at IS NULL)),
  UNIQUE (job_id, number)
) STRICT;
CREATE UNIQUE INDEX job_attempts_running ON job_attempts(job_id)
  WHERE ended_at IS NULL;

CREATE TABLE artifacts (
  id INTEGER PRIMARY KEY,
  job_id INTEGER NOT NULL UNIQUE REFERENCES jobs ON DELETE CASCADE,
  path TEXT NOT NULL CHECK (length(path) > 0),
  bytes INTEGER NOT NULL CHECK (bytes > 0),
  height INTEGER CHECK (height > 0),
  bitrate INTEGER CHECK (bitrate > 0),
  created_at INTEGER NOT NULL
) STRICT;
CREATE TABLE subtitles (
  id INTEGER PRIMARY KEY,
  artifact_id INTEGER NOT NULL REFERENCES artifacts ON DELETE CASCADE,
  language TEXT NOT NULL CHECK (length(language) > 0),
  source TEXT NOT NULL CHECK (source IN ('official', 'automatic')),
  format TEXT NOT NULL CHECK (format IN ('srt', 'vtt', 'mov_text')),
  mode TEXT NOT NULL CHECK (mode IN ('separate', 'embedded')),
  path TEXT NOT NULL CHECK (length(path) > 0),
  UNIQUE (artifact_id, language, source, format, mode, path)
) STRICT;
'''),
];

const mediaMigrations = [
  ...initialMigrations,
  Migration(2, 'catalog_and_job_planning', '''
CREATE TABLE catalog_details (
  youtube_id TEXT PRIMARY KEY REFERENCES videos ON DELETE CASCADE,
  metadata TEXT NOT NULL
) STRICT;
CREATE TABLE catalog_playlist_slots (
  playlist_id TEXT NOT NULL REFERENCES playlists ON DELETE CASCADE,
  position INTEGER NOT NULL CHECK (position > 0),
  youtube_id TEXT REFERENCES videos,
  metadata TEXT NOT NULL,
  PRIMARY KEY (playlist_id, position)
) STRICT;
CREATE TABLE planned_jobs (
  job_id INTEGER PRIMARY KEY REFERENCES jobs ON DELETE CASCADE,
  file_key TEXT NOT NULL,
  physical_file_key TEXT,
  folder_key TEXT NOT NULL,
  options TEXT NOT NULL,
  conflict TEXT NOT NULL CHECK (conflict IN ('none', 'replace', 'rename')),
  reuse_path TEXT,
  original_title TEXT NOT NULL
) STRICT;
CREATE INDEX planned_jobs_file ON planned_jobs(file_key);
CREATE INDEX planned_jobs_physical_file ON planned_jobs(physical_file_key);
CREATE INDEX planned_jobs_folder ON planned_jobs(folder_key);
'''),
  Migration(3, 'artifact_attestations', '''
CREATE TABLE artifact_attestations (
  artifact_id INTEGER PRIMARY KEY REFERENCES artifacts ON DELETE CASCADE,
  physical_key TEXT NOT NULL CHECK (length(physical_key) > 0),
  sha256 TEXT NOT NULL CHECK (length(sha256) = 64 AND sha256 NOT GLOB '*[^0-9a-f]*'),
  duration_ms INTEGER CHECK (duration_ms > 0),
  video_codec TEXT,
  audio_codec TEXT,
  audio_expected INTEGER CHECK (audio_expected IN (0, 1))
) STRICT;
CREATE INDEX artifact_attestations_physical ON artifact_attestations(physical_key);
CREATE INDEX artifacts_attested_path ON artifacts(path COLLATE NOCASE);
'''),
  Migration(4, 'execution_publication', '''
CREATE TABLE execution_runs (
  attempt_id INTEGER PRIMARY KEY REFERENCES job_attempts ON DELETE CASCADE,
  stage TEXT NOT NULL,
  staging TEXT,
  intent TEXT,
  issue TEXT,
  detail TEXT,
  warnings TEXT NOT NULL DEFAULT '[]',
  updated_at INTEGER NOT NULL
) STRICT;
CREATE TABLE artifact_path_owners (
  path_key TEXT PRIMARY KEY,
  artifact_id INTEGER NOT NULL UNIQUE REFERENCES artifacts ON DELETE CASCADE
) STRICT;
CREATE TABLE artifact_supersessions (
  artifact_id INTEGER PRIMARY KEY REFERENCES artifacts ON DELETE CASCADE,
  replacement_id INTEGER NOT NULL REFERENCES artifacts ON DELETE CASCADE,
  replaced_at INTEGER NOT NULL
) STRICT;
'''),
  Migration(5, 'preserved_sources', '''
CREATE TABLE execution_sources (
  attempt_id INTEGER PRIMARY KEY REFERENCES execution_runs(attempt_id) ON DELETE CASCADE,
  video_id TEXT NOT NULL REFERENCES videos(youtube_id),
  output_profile TEXT NOT NULL,
  target_key TEXT NOT NULL,
  tracks TEXT NOT NULL
) STRICT;
CREATE TABLE execution_retries (
  attempt_id INTEGER PRIMARY KEY REFERENCES execution_runs(attempt_id) ON DELETE CASCADE,
  previous_attempt_id INTEGER NOT NULL REFERENCES execution_runs(attempt_id),
  source_attempt_id INTEGER NOT NULL REFERENCES execution_sources(attempt_id),
  CHECK (attempt_id > previous_attempt_id AND previous_attempt_id >= source_attempt_id)
) STRICT;
'''),
  Migration(6, 'conversion_performance', '''
ALTER TABLE execution_runs ADD COLUMN conversion_preferences TEXT;
CREATE TABLE conversion_settings (
  id INTEGER PRIMARY KEY CHECK (id=1),
  preferences TEXT NOT NULL
) STRICT;
CREATE TABLE execution_encoders (
  attempt_id INTEGER NOT NULL REFERENCES execution_runs(attempt_id) ON DELETE CASCADE,
  sequence INTEGER NOT NULL CHECK (sequence > 0),
  encoder TEXT NOT NULL,
  device TEXT,
  outcome TEXT NOT NULL,
  recorded_at INTEGER NOT NULL,
  PRIMARY KEY(attempt_id, sequence)
) STRICT;
'''),
  Migration(7, 'unified_workspace', '''
CREATE TABLE workspace_settings (
  id INTEGER PRIMARY KEY CHECK (id=1),
  destination TEXT NOT NULL DEFAULT '',
  output TEXT,
  keep_original INTEGER NOT NULL DEFAULT 0 CHECK (keep_original IN (0,1))
) STRICT;
INSERT INTO workspace_settings(id) VALUES (1);
CREATE TABLE workspace_rows (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  source_key TEXT UNIQUE,
  playlist_id TEXT REFERENCES playlists,
  playlist_title TEXT,
  original_position INTEGER NOT NULL CHECK (original_position > 0),
  youtube_id TEXT REFERENCES videos,
  metadata TEXT NOT NULL,
  selected INTEGER NOT NULL CHECK (selected IN (0,1)),
  output TEXT,
  destination TEXT,
  decision TEXT,
  alternative TEXT,
  reuse INTEGER NOT NULL DEFAULT 0 CHECK (reuse IN (0,1)),
  job_id INTEGER UNIQUE REFERENCES jobs
) STRICT;
CREATE INDEX workspace_rows_video ON workspace_rows(youtube_id);
CREATE INDEX workspace_rows_playlist ON workspace_rows(playlist_id);
CREATE TABLE workspace_folders (
  playlist_id TEXT PRIMARY KEY REFERENCES playlists,
  destination TEXT,
  folder_name TEXT,
  decision TEXT NOT NULL
) STRICT;
CREATE TABLE workspace_hidden_jobs (
  job_id INTEGER PRIMARY KEY REFERENCES jobs
) STRICT;
ALTER TABLE planned_jobs ADD COLUMN authorized_conversion TEXT;
'''),
  Migration(8, 'native_output_and_playlist_preferences', '''
CREATE TABLE jobs_new (
  id INTEGER PRIMARY KEY,
  youtube_id TEXT NOT NULL REFERENCES videos,
  playlist_id TEXT REFERENCES playlists,
  position INTEGER,
  output_profile TEXT NOT NULL CHECK (length(output_profile) > 0),
  output_format TEXT NOT NULL CHECK (output_format IN ('mp4', 'mp3', 'original')),
  quality TEXT NOT NULL CHECK (length(quality) > 0),
  destination TEXT NOT NULL CHECK (length(destination) > 0),
  destination_key TEXT NOT NULL CHECK (length(destination_key) > 0),
  status TEXT NOT NULL CHECK (status IN (
    'queued', 'querying', 'downloading', 'merging', 'converting', 'validating',
    'paused', 'interrupted', 'succeeded', 'failed', 'cancelled', 'unavailable')),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL CHECK (updated_at >= created_at),
  CHECK ((playlist_id IS NULL) = (position IS NULL)),
  CHECK (position > 0)
) STRICT;
INSERT INTO jobs_new (
  id, youtube_id, playlist_id, position, output_profile, output_format,
  quality, destination, destination_key, status, created_at, updated_at
) SELECT id, youtube_id, playlist_id, position, output_profile, output_format,
  quality, destination, destination_key, status, created_at, updated_at FROM jobs;
DROP TABLE jobs;
ALTER TABLE jobs_new RENAME TO jobs;
CREATE UNIQUE INDEX jobs_active_identity ON jobs(youtube_id, output_profile, destination_key)
  WHERE status IN ('queued', 'querying', 'downloading', 'merging', 'converting',
                   'validating', 'paused', 'interrupted');
CREATE INDEX jobs_status_created ON jobs(status, created_at);
CREATE INDEX jobs_video ON jobs(youtube_id);
CREATE INDEX jobs_playlist ON jobs(playlist_id, position);
ALTER TABLE workspace_folders ADD COLUMN output TEXT;
''', rebuildsTables: true),
  Migration(9, 'authorized_batches_and_maintenance', '''
CREATE TABLE authorized_batches (
  id INTEGER PRIMARY KEY,
  authorized_at INTEGER NOT NULL,
  keep_original INTEGER NOT NULL CHECK (keep_original IN (0,1)),
  conversion_preferences TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('paused','running','completed')),
  issue TEXT
) STRICT;
CREATE TABLE authorized_batch_jobs (
  batch_id INTEGER NOT NULL REFERENCES authorized_batches(id),
  position INTEGER NOT NULL CHECK (position>0),
  job_id INTEGER NOT NULL UNIQUE REFERENCES jobs(id),
  outcome TEXT,
  PRIMARY KEY (batch_id,position)
) STRICT;
CREATE TABLE inactive_artifacts (
  artifact_id INTEGER PRIMARY KEY REFERENCES artifacts(id),
  confirmed_missing_at INTEGER NOT NULL
) STRICT;
CREATE TABLE staging_identities (
  attempt_id INTEGER PRIMARY KEY REFERENCES execution_runs(attempt_id),
  physical_key TEXT NOT NULL,
  removed_at INTEGER
) STRICT;
ALTER TABLE workspace_rows ADD COLUMN redownload INTEGER NOT NULL DEFAULT 0
  CHECK (redownload IN (0,1));
'''),
  Migration(10, 'queue_limits_and_recovery', '''
CREATE TABLE queue_settings (
  id INTEGER PRIMARY KEY CHECK (id=1),
  download_limit INTEGER NOT NULL CHECK (download_limit BETWEEN 1 AND 5),
  processing_limit INTEGER NOT NULL CHECK (processing_limit BETWEEN 1 AND 5)
) STRICT;
ALTER TABLE authorized_batches ADD COLUMN download_limit INTEGER NOT NULL DEFAULT 1
  CHECK (download_limit BETWEEN 1 AND 5);
ALTER TABLE authorized_batches ADD COLUMN processing_limit INTEGER NOT NULL DEFAULT 1
  CHECK (processing_limit BETWEEN 1 AND 5);
ALTER TABLE authorized_batches ADD COLUMN effective_processing INTEGER NOT NULL DEFAULT 1
  CHECK (effective_processing BETWEEN 1 AND 5);
ALTER TABLE authorized_batches ADD COLUMN retry_not_before INTEGER;
ALTER TABLE authorized_batch_jobs ADD COLUMN item_paused INTEGER NOT NULL DEFAULT 0
  CHECK (item_paused IN (0,1));
ALTER TABLE authorized_batch_jobs ADD COLUMN retries INTEGER NOT NULL DEFAULT 0
  CHECK (retries BETWEEN 0 AND 3);
ALTER TABLE authorized_batch_jobs ADD COLUMN interruption TEXT
  CHECK (interruption IN ('paused','cancelled','interrupted'));
ALTER TABLE authorized_batch_jobs ADD COLUMN playlist_id TEXT;
ALTER TABLE authorized_batch_jobs ADD COLUMN occurrence INTEGER;
UPDATE authorized_batch_jobs SET
  playlist_id=(SELECT playlist_id FROM jobs WHERE jobs.id=job_id),
  occurrence=(SELECT position FROM jobs WHERE jobs.id=job_id);
CREATE INDEX authorized_jobs_group ON authorized_batch_jobs(playlist_id,batch_id);
CREATE TABLE authorized_queue_events (
  id INTEGER PRIMARY KEY,
  batch_id INTEGER NOT NULL REFERENCES authorized_batches(id),
  job_id INTEGER REFERENCES jobs(id),
  event TEXT NOT NULL,
  issue TEXT,
  recorded_at INTEGER NOT NULL
) STRICT;
CREATE INDEX authorized_events_batch ON authorized_queue_events(batch_id,id);
'''),
  Migration(11, 'independent_subtitles', '''
CREATE TABLE provider_limits (
  provider TEXT PRIMARY KEY,
  retry_not_before INTEGER NOT NULL
) STRICT;
CREATE TABLE subtitle_attempts (
  id INTEGER PRIMARY KEY,
  youtube_id TEXT NOT NULL REFERENCES videos(youtube_id),
  job_id INTEGER REFERENCES jobs(id),
  media_artifact_id INTEGER REFERENCES artifacts(id),
  language TEXT,
  source TEXT CHECK (source IN ('official','automatic')),
  format TEXT NOT NULL CHECK (format IN ('srt','vtt')),
  mode TEXT NOT NULL CHECK (mode IN ('separate','embedded')),
  destination TEXT NOT NULL,
  path TEXT,
  path_key TEXT,
  staging TEXT,
  staging_identity TEXT,
  intent TEXT,
  state TEXT NOT NULL CHECK (state IN
    ('pending','publishing','succeeded','failed','blocked','unavailable','interrupted')),
  issue TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
) STRICT;
CREATE INDEX subtitle_attempts_video ON subtitle_attempts(youtube_id,id);
CREATE UNIQUE INDEX subtitle_pending_path ON subtitle_attempts(path_key)
  WHERE path_key IS NOT NULL AND state IN ('pending','publishing','interrupted');
CREATE TABLE subtitle_artifacts (
  id INTEGER PRIMARY KEY,
  attempt_id INTEGER NOT NULL UNIQUE REFERENCES subtitle_attempts(id),
  youtube_id TEXT NOT NULL REFERENCES videos(youtube_id),
  media_artifact_id INTEGER REFERENCES artifacts(id),
  language TEXT NOT NULL,
  source TEXT NOT NULL CHECK (source IN ('official','automatic')),
  format TEXT NOT NULL CHECK (format IN ('srt','vtt','mov_text')),
  mode TEXT NOT NULL CHECK (mode IN ('separate','embedded')),
  destination_key TEXT NOT NULL,
  path TEXT NOT NULL,
  path_key TEXT NOT NULL,
  stamp TEXT NOT NULL,
  bytes INTEGER NOT NULL CHECK (bytes>0),
  created_at INTEGER NOT NULL,
  missing_at INTEGER
) STRICT;
CREATE UNIQUE INDEX subtitle_available_identity
  ON subtitle_artifacts(youtube_id,language COLLATE NOCASE,source,format,mode,destination_key)
  WHERE missing_at IS NULL AND mode='separate';
CREATE UNIQUE INDEX subtitle_active_path ON subtitle_artifacts(path_key)
  WHERE missing_at IS NULL AND mode='separate';
CREATE TABLE media_previous_versions (
  id INTEGER PRIMARY KEY,
  artifact_id INTEGER NOT NULL REFERENCES artifacts(id),
  subtitle_attempt_id INTEGER NOT NULL UNIQUE REFERENCES subtitle_attempts(id),
  backup_path TEXT NOT NULL,
  stamp TEXT NOT NULL,
  replaced_at INTEGER NOT NULL
) STRICT;
'''),
  Migration(12, 'verified_partial_transfers', '''
CREATE TABLE partial_transfers (
  attempt_id INTEGER NOT NULL REFERENCES execution_runs(attempt_id),
  format_id TEXT NOT NULL,
  youtube_id TEXT NOT NULL REFERENCES videos(youtube_id),
  output_identity TEXT NOT NULL,
  destination_key TEXT NOT NULL,
  representation TEXT NOT NULL,
  path TEXT NOT NULL,
  staging_identity TEXT NOT NULL,
  stamp TEXT NOT NULL,
  PRIMARY KEY(attempt_id,format_id)
) STRICT;
CREATE INDEX partial_identity ON partial_transfers(youtube_id,output_identity,destination_key,format_id);
'''),
  Migration(13, 'access_diagnostics_and_managed_engines', '''
CREATE TABLE access_configuration (
  id INTEGER PRIMARY KEY CHECK (id=1),
  mode TEXT NOT NULL CHECK (mode IN ('anonymous','firefox','cookieFile')),
  revision INTEGER NOT NULL CHECK (revision>=0),
  sealed_reference BLOB,
  CHECK ((mode='anonymous')=(sealed_reference IS NULL)),
  CHECK (sealed_reference IS NULL OR length(sealed_reference) BETWEEN 1 AND 16384)
) STRICT;
INSERT INTO access_configuration VALUES (1,'anonymous',0,NULL);
CREATE TABLE access_staging (
  folder TEXT PRIMARY KEY,
  folder_identity TEXT NOT NULL,
  file_identity TEXT NOT NULL
) STRICT;
ALTER TABLE authorized_batches ADD COLUMN access_revision INTEGER NOT NULL DEFAULT 0
  CHECK (access_revision>=0);
CREATE TABLE technical_log (
  id INTEGER PRIMARY KEY,
  recorded_at INTEGER NOT NULL,
  level INTEGER NOT NULL CHECK (level BETWEEN 0 AND 2),
  component INTEGER NOT NULL CHECK (component BETWEEN 0 AND 6),
  operation INTEGER NOT NULL CHECK (operation BETWEEN 0 AND 9),
  outcome INTEGER NOT NULL CHECK (outcome BETWEEN 0 AND 15),
  duration_ms INTEGER CHECK (duration_ms>=0),
  exit_code INTEGER
) STRICT;
CREATE INDEX technical_log_date ON technical_log(recorded_at);
CREATE TABLE managed_components (
  component TEXT PRIMARY KEY CHECK (component IN ('ytDlp','ffmpeg','deno')),
  active TEXT NOT NULL,
  previous TEXT
) STRICT;
CREATE TABLE update_history (
  id INTEGER PRIMARY KEY,
  component TEXT NOT NULL CHECK (component IN ('ytDlp','ffmpeg','deno','mediaFlow')),
  version TEXT NOT NULL CHECK (length(version) BETWEEN 1 AND 64),
  state TEXT NOT NULL CHECK (state IN ('staged','activated','reverted','interrupted')),
  proof TEXT NOT NULL,
  recorded_at INTEGER NOT NULL
) STRICT;
'''),
  Migration(14, 'queue_diagnostics_and_engine_restore', '''
ALTER TABLE technical_log ADD COLUMN queue_event TEXT CHECK (queue_event IN
  ('authorized','started','done','failed','blocked','cancelled','paused','interrupted','drained',
   'suspended','recovered','providerBackoff','transientRetry','itemResumed','itemPaused',
   'itemInterrupted','requestedPause','requestedCancel','requestedInterrupted'));
CREATE TRIGGER technical_queue_event AFTER INSERT ON authorized_queue_events
WHEN NEW.event IN
  ('authorized','started','done','failed','blocked','cancelled','paused','interrupted','drained',
   'suspended','recovered','providerBackoff','transientRetry','itemResumed','itemPaused',
   'itemInterrupted','requested_pause','requested_cancel','requested_interrupted')
BEGIN
  INSERT INTO technical_log(recorded_at,level,component,operation,outcome,queue_event)
  VALUES(NEW.recorded_at,
    CASE WHEN NEW.issue IS NULL THEN 0 ELSE 1 END,0,
    CASE WHEN NEW.event='recovered' THEN 8 ELSE 9 END,
    CASE NEW.issue
      WHEN 'uncertain' THEN 12 WHEN 'providerLimit' THEN 8
      WHEN 'authentication' THEN 5 WHEN 'robot' THEN 7
      WHEN 'cancelled' THEN 2 WHEN 'busy' THEN 11
      ELSE CASE WHEN NEW.issue IS NULL THEN 0 ELSE 1 END END,
    CASE NEW.event WHEN 'requested_pause' THEN 'requestedPause'
      WHEN 'requested_cancel' THEN 'requestedCancel'
      WHEN 'requested_interrupted' THEN 'requestedInterrupted' ELSE NEW.event END);
  DELETE FROM technical_log WHERE id<=(SELECT max(id)-3000 FROM technical_log)
    OR recorded_at<NEW.recorded_at-2592000000;
END;
CREATE TABLE original_engine_configuration (
  component TEXT PRIMARY KEY CHECK (component IN ('ytDlp','ffmpeg','deno')),
  proof TEXT NOT NULL
) STRICT;
CREATE TABLE update_staging_files (
  intent_id INTEGER NOT NULL REFERENCES update_history(id),
  name TEXT NOT NULL,
  identity TEXT NOT NULL,
  PRIMARY KEY(intent_id,name)
) STRICT;
'''),
  Migration(15, 'desktop_preferences', '''
CREATE TABLE desktop_preferences (
  key TEXT PRIMARY KEY CHECK (key IN
    ('desktop.clipboard', 'desktop.minimize', 'desktop.notifications')),
  enabled INTEGER NOT NULL CHECK (enabled IN (0,1))
) STRICT;
'''),
];

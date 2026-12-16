CREATE TABLE IF NOT EXISTS schema_info(version INTEGER NOT NULL);
INSERT INTO schema_info(version) SELECT 1 WHERE NOT EXISTS(SELECT 1 FROM schema_info);
CREATE TABLE IF NOT EXISTS jobs(
 id TEXT PRIMARY KEY, app_id TEXT NOT NULL, kind TEXT NOT NULL,
 status TEXT NOT NULL CHECK(status IN ('running','completed','failed','uncertain','interrupted')),
 stage TEXT NOT NULL, message TEXT NOT NULL, started_at TEXT NOT NULL, finished_at TEXT,
 release_id TEXT, retry_of TEXT REFERENCES jobs(id));
CREATE TABLE IF NOT EXISTS releases(
 id TEXT PRIMARY KEY, app_id TEXT NOT NULL, version TEXT NOT NULL,
 package_sha256 TEXT NOT NULL, installer_sha256 TEXT NOT NULL, detection_sha256 TEXT NOT NULL,
 configuration_sha256 TEXT NOT NULL, metadata_sha256 TEXT NOT NULL,
 directory TEXT NOT NULL UNIQUE, metadata TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TRIGGER IF NOT EXISTS release_immutable_update BEFORE UPDATE ON releases BEGIN SELECT RAISE(ABORT,'Release records are immutable'); END;
CREATE TRIGGER IF NOT EXISTS release_immutable_delete BEFORE DELETE ON releases BEGIN SELECT RAISE(ABORT,'Release records are immutable'); END;
CREATE TABLE IF NOT EXISTS vm_tests(
 id TEXT PRIMARY KEY, release_id TEXT NOT NULL REFERENCES releases(id), report_sha256 TEXT NOT NULL,
 report TEXT NOT NULL, recorded_by TEXT NOT NULL, recorded_at TEXT NOT NULL);
CREATE TRIGGER IF NOT EXISTS test_immutable BEFORE UPDATE ON vm_tests BEGIN SELECT RAISE(ABORT,'VM evidence is immutable'); END;
CREATE TABLE IF NOT EXISTS approvals(
 id TEXT PRIMARY KEY, release_id TEXT NOT NULL REFERENCES releases(id), test_id TEXT REFERENCES vm_tests(id),
 metadata_sha256 TEXT NOT NULL, approved_by TEXT NOT NULL, approved_at TEXT NOT NULL,
 revoked_at TEXT, reason TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS publications(
 id TEXT PRIMARY KEY, release_id TEXT NOT NULL REFERENCES releases(id), approval_id TEXT NOT NULL REFERENCES approvals(id),
 tenant_id TEXT NOT NULL, marker TEXT NOT NULL UNIQUE, phase TEXT NOT NULL,
 app_id TEXT, content_version TEXT, content_file_id TEXT, superseded_app_id TEXT, assignment_id TEXT,
 pilot_group_id TEXT NOT NULL, intent TEXT NOT NULL, started_at TEXT NOT NULL, completed_at TEXT, message TEXT NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS one_publication_per_release ON publications(release_id);
CREATE TABLE IF NOT EXISTS publication_targets(
 publication_id TEXT NOT NULL REFERENCES publications(id), group_id TEXT NOT NULL,
 intent TEXT NOT NULL, exclude INTEGER NOT NULL CHECK(exclude IN (0,1)),
 assignment_id TEXT, PRIMARY KEY(publication_id,group_id));
-- Resolved targets are saved before publication; local references remain stable.
CREATE TABLE IF NOT EXISTS publication_dependency_plans(
 publication_id TEXT PRIMARY KEY REFERENCES publications(id),
 plan TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS tracked_dependency_updates(
 id TEXT PRIMARY KEY, tenant_id TEXT NOT NULL, dependency_app_id TEXT NOT NULL,
 publication_id TEXT NOT NULL REFERENCES publications(id), parent_app_id TEXT NOT NULL,
 marker TEXT NOT NULL, before_relationships TEXT NOT NULL, after_relationships TEXT NOT NULL,
 dependencies TEXT NOT NULL, state TEXT NOT NULL, requested_at TEXT NOT NULL,
 completed_at TEXT, message TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS tracked_dependency_state ON tracked_dependency_updates(tenant_id,state);
CREATE TABLE IF NOT EXISTS audit(
 id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, actor TEXT NOT NULL,
 action TEXT NOT NULL, subject TEXT NOT NULL, message TEXT NOT NULL);
CREATE TRIGGER IF NOT EXISTS audit_no_update BEFORE UPDATE ON audit BEGIN SELECT RAISE(ABORT,'Audit is append-only'); END;
CREATE TRIGGER IF NOT EXISTS audit_no_delete BEFORE DELETE ON audit BEGIN SELECT RAISE(ABORT,'Audit is append-only'); END;
CREATE INDEX IF NOT EXISTS release_app ON releases(app_id,created_at);
CREATE INDEX IF NOT EXISTS jobs_status ON jobs(status,started_at);
CREATE TABLE IF NOT EXISTS source_observations(
 app_id TEXT PRIMARY KEY, version TEXT NOT NULL, installer_sha256 TEXT NOT NULL,
 configuration_sha256 TEXT NOT NULL, provenance TEXT NOT NULL, checked_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS automation_policies(
 id TEXT PRIMARY KEY, app_id TEXT NOT NULL UNIQUE, enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
 configuration_sha256 TEXT NOT NULL, tenant_id TEXT NOT NULL, client_id TEXT NOT NULL,
 certificate_thumbprint TEXT NOT NULL, baseline_release_id TEXT NOT NULL REFERENCES releases(id),
 authorized_by TEXT NOT NULL, authorized_at TEXT NOT NULL, changed_at TEXT NOT NULL);
-- Separate additive table preserves existing certificate policies and immutable history.
CREATE TABLE IF NOT EXISTS automation_authentication(
 app_id TEXT PRIMARY KEY, authentication_method TEXT NOT NULL CHECK(authentication_method IN ('certificate','secret')));
CREATE TABLE IF NOT EXISTS deployment_actions(
 id TEXT PRIMARY KEY, publication_id TEXT NOT NULL REFERENCES publications(id),
 kind TEXT NOT NULL, state TEXT NOT NULL, requested_by TEXT NOT NULL,
 requested_at TEXT NOT NULL, completed_at TEXT, message TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS group_labels(
 tenant_id TEXT NOT NULL, id TEXT NOT NULL, display_name TEXT NOT NULL, checked_at TEXT NOT NULL,
 PRIMARY KEY(tenant_id,id));
CREATE TABLE IF NOT EXISTS public_metadata_cache(
 cache_key TEXT PRIMARY KEY, payload TEXT NOT NULL, payload_sha256 TEXT NOT NULL,
 fetched_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS source_throttles(host TEXT PRIMARY KEY, retry_after TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS update_failures(
 app_id TEXT PRIMARY KEY, configuration_sha256 TEXT NOT NULL, failure_count INTEGER NOT NULL,
 category TEXT NOT NULL, next_action TEXT NOT NULL, next_attempt_at TEXT NOT NULL,
 detail TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS intune_retention_actions(
 id TEXT PRIMARY KEY, tenant_id TEXT NOT NULL, local_app_id TEXT NOT NULL,
 state TEXT NOT NULL, plan TEXT NOT NULL, requested_at TEXT NOT NULL,
 completed_at TEXT, message TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS intune_archives(
 tenant_id TEXT NOT NULL, app_id TEXT NOT NULL, release_id TEXT NOT NULL,
 action_id TEXT NOT NULL, deleted_at TEXT NOT NULL, PRIMARY KEY(tenant_id,app_id));

-- Sensitive stream. Pipe directly to import.py --preserve-access.
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SELECT json_build_array('version',3);
SELECT json_build_array('calendar',c.id,c.name,d.synctoken)
FROM calendar c
LEFT JOIN dav_calendarinstances i ON i.principaluri='principals/'||c.id::text AND i.access=1
LEFT JOIN dav_calendars d ON d.id=i.calendarid;
SELECT json_build_array('user',caldav_handle,managed_by_calendar_id,full_name,email,
 email_verified_at IS NOT NULL,roles::jsonb ? 'ROLE_ADMIN',id,
 CASE WHEN managed_by_calendar_id IS NULL THEN password END,must_change_password)
FROM users;
SELECT json_build_array('member',m.calendar_id,u.caldav_handle,m.role,m.blocked_at IS NOT NULL,
 m.notify_on_new_events,m.ics_feed_token_lookup,i.uri)
FROM calendar_member m JOIN users u ON u.id=m.user_id
LEFT JOIN dav_calendarinstances owner ON owner.principaluri='principals/'||m.calendar_id::text AND owner.access=1
LEFT JOIN dav_calendarinstances i ON i.calendarid=owner.calendarid AND i.principaluri='principals/'||u.id::text;
SELECT json_build_array('device',p.id,u.caldav_handle,p.label,p.token_hash,extract(epoch FROM p.last_used_at)::bigint)
FROM app_password p JOIN users u ON u.id=p.user_id WHERE p.revoked_at IS NULL;

-- Sabre records the token BEFORE the operation, while Zig stores the revision AFTER.
-- An empty URI represents metadata, not an event. Keep the calendar watermark above.
WITH latest AS (
 SELECT DISTINCT ON (calendarid,uri) calendarid,uri,synctoken,operation
 FROM dav_calendarchanges WHERE uri<>'' ORDER BY calendarid,uri,synctoken DESC
)
SELECT json_build_array('change',c.id,coalesce(o.uri,h.uri),h.synctoken+1,
 o.calendardata,o.uid,o.etag,h.operation)
FROM latest h FULL JOIN dav_calendarobjects o USING(calendarid,uri)
LEFT JOIN dav_calendarinstances i ON i.calendarid=coalesce(o.calendarid,h.calendarid) AND i.access=1
LEFT JOIN calendar c ON i.principaluri='principals/'||c.id::text;
SELECT json_build_array('counts',
 (SELECT count(*) FROM calendar),(SELECT count(*) FROM users),
 (SELECT count(*) FROM calendar_member),(SELECT count(*) FROM dav_calendarobjects),
 (SELECT count(*) FROM app_password WHERE revoked_at IS NULL),
 (SELECT count(ics_feed_token_lookup) FROM calendar_member),
 (SELECT count(*) FROM (SELECT DISTINCT calendarid,uri FROM dav_calendarchanges WHERE uri<>'') history));
COMMIT;

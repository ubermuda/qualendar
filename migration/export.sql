-- Run with psql -XqAt -v ON_ERROR_STOP=1. One consistent read-only snapshot.
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SELECT json_build_array('version', 2);
SELECT json_build_array('calendar',id,name) FROM calendar ORDER BY id;
SELECT json_build_array('user',caldav_handle,managed_by_calendar_id,full_name,email,
 email_verified_at IS NOT NULL,roles::jsonb ? 'ROLE_ADMIN')
FROM users ORDER BY id;
SELECT json_build_array('member',m.calendar_id,u.caldav_handle,m.role,m.blocked_at IS NOT NULL,m.notify_on_new_events)
FROM calendar_member m JOIN users u ON u.id=m.user_id;
SELECT json_build_array('event',c.id,o.uri,o.id,o.calendardata,o.uid)
FROM dav_calendarobjects o
LEFT JOIN dav_calendarinstances i ON i.calendarid=o.calendarid AND i.access=1
LEFT JOIN calendar c ON i.principaluri='principals/'||c.id::text
ORDER BY o.id;
SELECT json_build_array('counts',
  (SELECT count(*) FROM calendar),(SELECT count(*) FROM users),
  (SELECT count(*) FROM calendar_member),(SELECT count(*) FROM dav_calendarobjects));
COMMIT;

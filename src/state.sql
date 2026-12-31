SELECT CASE WHEN u.must_change THEN json_object('login',?1,'mustChange',1) ELSE json_object(
  'login', ?1,'davUsername',?3,'principal',coalesce(u.dav_uuid,u.login),'display',u.display,'email',u.email,'verified',u.verified,'admin',u.admin,
  'mustChange',u.must_change,'mail',?2='1',
  'pairing',(SELECT label FROM pairings WHERE login=?1 AND expires>unixepoch()),
  'revoked',json((SELECT json_group_array(json_object('id',id,'label',label,'revoked',revoked)) FROM revoked_devices WHERE login=?1)),
  'devices', json((SELECT json_group_array(json_object('id',id,'label',label,'lastUsed',last_used)) FROM devices WHERE login=?1)),
  'calendars', json((
    SELECT json_group_array(json_object(
      'id',c.id,'title',c.title,'color',c.color,'role',m.role,'notify',m.notify,'feed',m.feed IS NOT NULL,
      'events',(SELECT count(*) FROM events WHERE calendar=c.id AND data IS NOT NULL),
      'members',json((SELECT json_group_array(json_object('login',login,'display',(SELECT display FROM users x WHERE x.login=members.login),'role',role,'blocked',blocked,'managed',login IN (SELECT login FROM managed),'connected',login IN (SELECT login FROM devices JOIN managed USING(login))))
                 FROM members WHERE calendar=c.id AND (m.role='owner' OR blocked=0))),
      'invites',json((SELECT json_group_array(json_object('id',id,'role',role,'expires',expires,'reusable',reusable))
                 FROM invitations WHERE calendar=c.id AND m.role='owner' AND expires>unixepoch()))
    ))
    FROM calendars c JOIN members m ON m.calendar=c.id WHERE m.login=?1 AND m.blocked=0
  ))
) END FROM users u WHERE u.login=?1

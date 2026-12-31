SELECT json_object(
 'users',json((SELECT json_group_array(json_object(
  'login',login,'display',display,'email',email,'verified',verified,'admin',admin,'pending',pending,'mustChange',must_change,
  'devices',(SELECT count(*) FROM devices d WHERE d.login=u.login)))
 FROM users u WHERE password<>'')),
 'calendars',json((SELECT json_group_array(json_object(
  'id',id,'title',title,'color',color,
  'events',(SELECT count(*) FROM events WHERE calendar=c.id AND data IS NOT NULL),
  'members',json((SELECT json_group_array(json_object(
     'login',m.login,'role',role,'blocked',blocked,'managed',m.login IN (SELECT login FROM managed)))
   FROM members m WHERE m.calendar=c.id))))
 FROM calendars c)))

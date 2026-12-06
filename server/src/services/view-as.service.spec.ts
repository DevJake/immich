it.todo('view-as start: creates a child session for the target with a one-hour expiry and an elevated PIN');
it.todo('view-as start: refuses a non-admin caller');
it.todo('view-as start: refuses an API key caller');
it.todo('view-as start: refuses a caller already in view-as');
it.todo('view-as start: refuses an admin target');
it.todo('view-as start: refuses the caller as target');
it.todo('view-as start: refuses a deleted or missing target');
it.todo('view-as start: logs admin, target, session and client ip');
it.todo('view-as gate: allows GET and HEAD');
it.todo('view-as gate: allows the read-only POST allowlist');
it.todo(
  'view-as gate: refuses asset update, album create, upload, pin change, session delete, preferences update and memory update',
);
it.todo('view-as auth: a view-as session resolves with viewAsBy set to the admin id');
it.todo('view-as auth: an ordinary child session has no viewAsBy');
it.todo('view-as auth: validateSession does not extend the pin or update device fields for a view-as session');
it.todo('view-as auth: a view-as session is elevated');
it.todo('view-as auth: a write in view-as is refused with view_as_read_only');
it.todo('view-as exit: restores the admin token and deletes the view-as session');
it.todo('view-as exit: restores the admin after the view-as session has expired');
it.todo('view-as exit: without a valid return cookie clears auth cookies and reports not restored');
it.todo('view-as exit: logs the end with its reason');
it.todo('view-as logout: logging out in view-as exits instead of ending the admin session');
it.todo('view-as status: reports the target and the admin during view-as and inactive otherwise');
it.todo("view-as sessions: the target's session list omits view-as sessions");
it.todo('view-as sessions: the target cannot delete a view-as session');

-- Row predicate of one Deep Data Security policy (data grant), whitespace
-- collapsed so the single column wraps cleanly. No rows when the grant has
-- no predicate — the end user sees all rows of the protected object.
-- @display
-- Binds: &owner, &grant_name  (plain identifiers)
SELECT REGEXP_REPLACE(MIN(g.predicate), '\s+', ' ') AS predicate
FROM   dba_data_grants g
WHERE  g.owner      = UPPER('&owner')
AND    g.grant_name = UPPER('&grant_name')
AND    g.predicate IS NOT NULL

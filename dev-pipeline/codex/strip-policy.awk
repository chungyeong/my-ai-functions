# Print user content with both generations of managed policy removed.
function start(kind) { if (block) bad = 1; block = kind }
function finish(kind) { if (block != kind) bad = 1; block = 0 }
/^<!-- BEGIN dev-pipeline constitution.*-->[[:space:]]*$/ { start(1); next }
/^<!-- END dev-pipeline constitution -->[[:space:]]*$/ { finish(1); next }
/^<!-- BEGIN DEV-PIPELINE GLOBAL POLICY -->[[:space:]]*$/ { start(2); next }
/^<!-- END DEV-PIPELINE GLOBAL POLICY -->[[:space:]]*$/ { finish(2); next }
!block { lines[++n] = $0 }
END {
  if (bad || block) exit 1
  while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--
  for (i = 1; i <= n; i++) print lines[i]
}

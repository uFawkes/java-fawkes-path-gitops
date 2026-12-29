#!/usr/bin/env bash
# A staging canary sends its own requests, so the error-rate check measures real endpoints (uFawkes/fawkes#3556).
# Staging only: a production canary with no traffic still pauses for a person.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail=0
for dir in . overlays/*; do
  out=$(kubectl kustomize "$dir")
  staging=$([ "$dir" = overlays/beta ] && echo True || echo False)
  if python3 -c "
import sys, yaml
docs = [d for d in yaml.safe_load_all(sys.stdin) if d]
by = {(d['kind'], d['metadata']['name']): d for d in docs}
steps = by[('Rollout', 'java-fawkes-path')]['spec']['strategy']['canary']['steps']
used = [i for i, s in enumerate(steps) if {'templateName': 'java-fawkes-path-synthetic-traffic'} in s.get('analysis', {}).get('templates', [])]
template = by.get(('AnalysisTemplate', 'java-fawkes-path-synthetic-traffic'))
if not $staging:
    sys.exit(0 if not used and template is None else 1)
assert used == [1], 'traffic step at %s, expected [1]' % used
metric, = template['spec']['metrics']
spec = metric['provider']['job']['spec']
args = {a['name']: a['value'] for a in template['spec']['args']}
assert args['target-url'] == 'http://java-fawkes-path', args
assert int(args['seconds']) >= 210, 'ends before the third error-rate measurement'
assert args['paths'] == '/api/health /actuator/health/readiness', 'paths this service does not serve only return 404: %s' % args['paths']
assert spec['activeDeadlineSeconds'] > int(args['seconds']), 'the Job would be killed before it finishes'
assert spec['template']['metadata']['labels']['app'] != 'java-fawkes-path', 'the Service would send traffic to the Job'
" <<< "$out"; then echo "PASS [$dir] synthetic traffic is staging only"; else echo "FAIL [$dir] synthetic traffic is staging only"; fail=1; fi
done
exit $fail

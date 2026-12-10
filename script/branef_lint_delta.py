"""Reject lint regressions against the fixed, published Branef source revision."""
import collections
import json
import re
import subprocess
import sys


def findings(document):
    result = collections.defaultdict(list)
    for file in document['files']:
        for offense in file['offenses']:
            message = offense['message']
            score = re.search(r'([0-9.]+)/[0-9.]+\]', message)
            key = (offense['cop_name'], message.split('[')[0].strip() if score else message)
            result[key].append(float(score[1]) if score else 0)
    return result


def regressions(previous, current):
    errors = []
    for key, values in current.items():
        old = previous.get(key, [])
        if len(values) > len(old) or any(new > before for new, before in zip(sorted(values, reverse=True), sorted(old, reverse=True))):
            errors.append(f'{key[0]}: {key[1]} (baseline={old}, current={values})')
    return errors


def rubocop(path, original=None):
    command = ['bundle', 'exec', 'rubocop', '--format', 'json']
    command.extend(['--stdin', path] if original is not None else [path])
    result = subprocess.run(command, input=original, text=True, capture_output=True, check=False)
    if result.returncode not in (0, 1):
        raise RuntimeError(result.stderr or result.stdout)
    return findings(json.loads(result.stdout))


def main():
    baseline, *paths = sys.argv[1:]
    subprocess.run(['git', 'cat-file', '-e', f'{baseline}^{{commit}}'], check=True)
    failures = []
    for path in paths:
        original = subprocess.run(['git', 'show', f'{baseline}:{path}'], capture_output=True, text=True, check=False)
        previous = rubocop(path, original.stdout) if original.returncode == 0 else {}
        current = rubocop(path)
        failures.extend(f'{path}: {message}' for message in regressions(previous, current))
        print(f'{path}: baseline={sum(map(len, previous.values()))}, current={sum(map(len, current.values()))}')
    print('\n'.join(failures) if failures else 'No new lint findings or increased complexity against the published baseline.')
    return bool(failures)


if __name__ == '__main__':
    sys.exit(main())

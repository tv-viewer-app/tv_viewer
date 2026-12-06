#!/usr/bin/env python3
"""Validate the five gen_l10n catalogs without requiring a Flutter SDK."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOCALES = ('en', 'de', 'ru', 'lo', 'zh')


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        assert key not in result, f'Duplicate JSON key: {key}'
        result[key] = value
    return result


def message_arguments(message):
    """Parse nested ICU messages, checking balanced braces and other branches."""
    arguments = set()
    plural_arguments = set()
    index = 0

    def parse(nested=False):
        nonlocal index
        while index < len(message):
            char = message[index]
            index += 1
            if char == '}':
                assert nested, f'Unexpected closing brace: {message}'
                return
            if char != '{':
                continue
            match = re.match(r'([A-Za-z]\w*)\s*([,}])', message[index:])
            assert match, f'Invalid argument at {index}: {message}'
            name, delimiter = match.groups()
            arguments.add(name)
            index += match.end()
            if delimiter == '}':
                continue
            kind = re.match(r'\s*(plural|select|selectordinal)\s*,\s*', message[index:])
            assert kind, f'Unsupported ICU expression: {message}'
            index += kind.end()
            if kind[1] != 'select':
                plural_arguments.add(name)
            branches = set()
            while True:
                whitespace = re.match(r'\s*', message[index:])
                index += whitespace.end()
                assert index < len(message), f'Unclosed ICU expression: {message}'
                if message[index] == '}':
                    index += 1
                    break
                branch = re.match(r'(=\d+|\w+)\s*\{', message[index:])
                assert branch, f'Invalid ICU branch: {message[index:]}'
                assert branch[1] not in branches, f'Duplicate ICU branch: {message}'
                branches.add(branch[1])
                index += branch.end()
                parse(nested=True)
            assert 'other' in branches, f'ICU expression needs other: {message}'
        assert not nested, f'Unclosed message: {message}'

    parse()
    return arguments, plural_arguments


def main():
    catalogs = {
        locale: json.loads(
            (ROOT / f'lib/l10n/app_{locale}.arb').read_text(),
            object_pairs_hook=unique_object,
        )
        for locale in LOCALES
    }
    reference = catalogs['en']
    keys = {key for key in reference if not key.startswith('@')}
    for locale, catalog in catalogs.items():
        assert set(catalog) == set(reference), f'{locale}: catalog/metadata keys differ'
        assert catalog['@@locale'] == locale
        for key in keys:
            value = catalog[key]
            assert isinstance(value, str) and value.strip(), f'{locale}.{key}: empty'
            metadata = catalog[f'@{key}']
            assert metadata.get('description'), f'{locale}.{key}: missing description'
            actual, plurals = message_arguments(value)
            placeholders = metadata.get('placeholders', {})
            assert actual == set(placeholders), f'{locale}.{key}: placeholder mismatch'
            assert placeholders == reference[f'@{key}'].get('placeholders', {}), (
                f'{locale}.{key}: placeholder metadata differs'
            )
            for name, details in placeholders.items():
                assert details.get('type') in ('String', 'int', 'num', 'double', 'DateTime')
                if name in plurals:
                    assert details['type'] in ('int', 'num', 'double')
            assert not re.search(r'\$\w|\$\{', value), f'{locale}.{key}: Dart interpolation'
    print(f'OK: {len(LOCALES)} catalogs, {len(keys)} messages; keys, metadata and ICU placeholders match.')


if __name__ == '__main__':
    main()

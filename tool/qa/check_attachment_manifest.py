"""Release gate for Android file VIEW ownership. Read `apkanalyzer manifest print` on stdin."""
import argparse
import sys
import xml.etree.ElementTree as ET

A = '{http://schemas.android.com/apk/res/android}'
VIEWER = 'com.hexadigitall.makaw.ExternalFileActivity'
TYPES = {'application/pdf', 'application/epub+zip', 'application/msword',
         'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
         'application/vnd.oasis.opendocument.text', 'application/rtf', 'text/rtf',
         'text/plain', 'image/*', 'audio/*', 'video/*'}
SCHEMES = {'file', 'content'}


def check(root, package):
    if root.tag != 'manifest' or root.get('package') != package:
        raise ValueError('APK manifest does not match the expected package')
    coverage = set()
    for activity in root.findall('application/activity') + root.findall('application/activity-alias'):
        owner = activity.get(A + 'name', '')
        if owner.startswith('.'):
            owner = package + owner
        for item in activity.findall('intent-filter'):
            actions = {a.get(A + 'name') for a in item.findall('action')}
            if owner == VIEWER and 'android.intent.action.MAIN' in actions:
                raise ValueError('external file viewer must not also be the launcher')
            if 'android.intent.action.VIEW' not in actions:
                continue
            data = item.findall('data')
            types = {d.get(A + 'mimeType') for d in data if A + 'mimeType' in d.attrib}
            schemes = {d.get(A + 'scheme') for d in data if A + 'scheme' in d.attrib}
            # Android MIME-only filters implicitly accept content and file URIs.
            file_schemes = (schemes or (SCHEMES if types else set())) & SCHEMES
            if not file_schemes:
                continue
            if owner != VIEWER or activity.tag != 'activity':
                raise ValueError(f'file VIEW declared on {owner}, expected {VIEWER}')
            if (activity.get(A + 'exported') != 'true' or activity.get(A + 'enabled', 'true') != 'true'
                    or activity.get(A + 'launchMode', '0') not in {'0', 'standard'}
                    or activity.get(A + 'taskAffinity') != '' or activity.get(A + 'excludeFromRecents') != 'true'):
                raise ValueError('external viewer activity export/task configuration changed')
            if any(c.get(A + 'name') == 'android.intent.category.DEFAULT' for c in item.findall('category')):
                coverage.update((scheme, mime) for scheme in file_schemes for mime in types)
    missing = {(s, t) for s in SCHEMES for t in TYPES} - coverage
    if missing:
        raise ValueError(f'missing default attachment declarations: {sorted(missing)}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--package', required=True, help='expected application ID of this exact APK')
    args = parser.parse_args()
    try:
        check(ET.parse(sys.stdin.buffer).getroot(), args.package)
    except (ValueError, ET.ParseError) as error:
        sys.exit(f'BLOCK: {error}')
    print(f'{args.package}: attachment declarations passed (not a caller/Back test)')

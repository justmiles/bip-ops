#!/usr/bin/env python3
"""Drop the image data from every .parkobj under a directory (keeps object.json only).

A headless OpenRCT2 server never loads object images (ImageTable::ReadJson only reads them
when the context loads images, which headless does not), so the server package needs only
each object's JSON. The images include preview art taken from the original games.
Each archive is rewritten next to itself and renamed over the original.
"""
import os
import sys
import zipfile


def strip(path):
    tmp = path + '.tmp'
    with zipfile.ZipFile(path) as src:
        data = src.read('object.json')
    with zipfile.ZipFile(tmp, 'w', zipfile.ZIP_DEFLATED) as dst:
        dst.writestr('object.json', data)
    os.replace(tmp, path)


def main(root):
    count = 0
    for dirpath, _, files in os.walk(root):
        for name in files:
            if name.endswith('.parkobj'):
                strip(os.path.join(dirpath, name))
                count += 1
            elif name.lower().endswith(('.png', '.dat')) and not name.endswith('.zipversion'):
                os.remove(os.path.join(dirpath, name))
    print(f'[openrct2-install] Image data removed from {count} objects')
    return 0 if count else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))

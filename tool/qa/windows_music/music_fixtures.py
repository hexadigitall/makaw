"""Generate disposable local music and failure cases (no third-party assets)."""
import argparse
from array import array
from math import pi, sin
from pathlib import Path
import struct
import subprocess
import wave


def chunk(name, value):
    return name + struct.pack('<I', len(value)) + value + (b'\0' if len(value) % 2 else b'')


def song(output, frequency, seconds, title):
    hz = 22050
    with output.open('xb') as stream:
        with wave.open(stream, 'wb') as wav:
            wav.setparams((1, 2, hz, 0, 'NONE', 'not compressed'))
            # Keep the short synthetic tone quiet, with a fade and a regular pulse.
            samples = array('h', (int(2100 * sin(2 * pi * frequency * i / hz) *
                                      (sin(pi * (i % hz) / hz) ** 2)) for i in range(hz)))
            wav.writeframes(samples.tobytes() * seconds)
        # The native property handler may or may not expose RIFF INFO tags.
        info = chunk(b'LIST', b'INFO' + chunk(b'INAM', title.encode('ascii') + b'\0') +
                     chunk(b'IART', b'Makaw QA\0'))
        stream.write(info)
        size = stream.tell()
        stream.seek(4)
        stream.write(struct.pack('<I', size - 8))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('folder', type=Path)
    parser.add_argument('--encoder', type=Path)
    args = parser.parse_args()
    root = args.folder.resolve()
    if not root.is_relative_to(Path('D:/Makaw-QA')) or root.exists():
        parser.error('use a new folder under D:/Makaw-QA')
    root.mkdir(parents=False)
    if args.encoder:
        encoder = args.encoder.resolve()
        if encoder.drive.upper() != 'D:' or not encoder.is_file():
            parser.error('use an existing encoder on D:')
        source = root.parent / 'encoder-input.wav'
        song(source, 440, 36, 'Quiet Pulse')
        subprocess.run([encoder, '-nostdin', '-n', '-hide_banner', '-loglevel', 'error',
                        '-i', source, '-map_metadata', '-1', '-codec:a', 'libmp3lame',
                        '-metadata', 'title=Quiet Pulse', '-metadata', 'artist=Makaw QA',
                        '-id3v2_version', '3', root / 'Pulse 440.mp3'], check=True)
    else:
        song(root / 'Pulse 440.wav', 440, 36, 'Quiet Pulse')
    song(root / 'Later 330.wav', 330, 20, 'Second Pulse')
    for name, content in [('Broken.wav', b'not audio'), ('password draft.wav', b'excluded fixture'),
                          ('desktop.ini', b'excluded fixture'), ('notes.txt', b'not music')]:
        with (root / name).open('xb') as handle:
            handle.write(content)


if __name__ == '__main__':
    main()

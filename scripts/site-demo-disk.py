#!/usr/bin/env python3
"""Writes the made-up disk of the website's screenshots into the folder given as argument.

The names, contents and dates are fixed, so that captures taken again show the same files.
Used by capture-site-screenshots.sh.
"""
import math
import os
import struct
import sys
import time
import wave

HOTEL = "Lakeside Hotel"
FILES = {
    "Welcome.txt": "Welcome to Lakeside.\n",
    f"{HOTEL}/Front Desk.toml": '[desk]\nopens = "06:00"\ncloses = "23:00"\nbell = true\n',
    f"{HOTEL}/Guest Ledger.csv": "room,guest,nights,rate\n101,M. Alder,2,48.00\n"
    '204,"Pike, J. and family",5,62.50\n209,S. Fern,1,48.00\n315,R. Vale,14,40.00\n',
    f"{HOTEL}/Housekeeping.yaml": "# Second floor\nshift: morning\nrooms: [201, 204, 209]\n"
    "linen:\n  sheets: 24\n  towels: 40\nquiet_hours: true\n",
    f"{HOTEL}/Key Cabinet.xml": '<cabinet><key room="101" spare="yes"/>'
    '<key room="204" spare="no"/><key room="315" spare="yes"/></cabinet>\n',
    f"{HOTEL}/Laundry Tickets.tsv": "ticket\troom\titems\n"
    + "".join(f"{4100 + n}\t{101 + n * 7 % 15}\t{2 + n % 5}\n" for n in range(48)),
    f"{HOTEL}/Room Service.json": '{"room":315,"guest":"R. Vale","orders":['
    '{"time":"07:15","item":"coffee","style":"black, two cups"},'
    '{"time":"07:20","item":"grapefruit","note":"juicy, not sliced"},'
    '{"time":"07:22","item":"bacon","note":"super crispy"}],'
    '"tip":4.25,"charge_to":"room"}\n',
    f"{HOTEL}/Shelf List.txt": "Top shelf: lamps\nMiddle: linen\nBottom: luggage tags\n",
    f"{HOTEL}/Staff Roster.csv": "name,desk,shift\nA. Birch,front,morning\n"
    "C. Reed,kitchen,morning\nD. Moss,night,night\nE. Lark,garden,day\n",
}
FOLDERS = [
    "Archive", "Boathouse", "Front Office", "Garden", "Kitchen", "Night Desk", "Workshop",
    f"{HOTEL}/Ballroom", f"{HOTEL}/Postcards", f"{HOTEL}/Rooms",
]
RECORDING = f"{HOTEL}/Tape 1130.wav"
RATE = 44100
SECONDS = 2


def recording(path):
    """A tone that swells in, so that the bytes in Hex look like a real recording."""
    frames = RATE * SECONDS
    samples = (
        int(20000 * min(1.0, n / 4000) * math.sin(n / 9 + n * n / 400000)) for n in range(frames)
    )
    with wave.open(path, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(b"".join(struct.pack("<h", s) for s in samples))


def stamp(path, index):
    """A fixed date for each item, a day and some minutes apart."""
    start = time.mktime((2026, 12, 3, 8, 0, 0, 0, 0, -1))
    moment = start + index * (86400 + 4020)
    os.utime(path, (moment, moment))


def main(root):
    for folder in [HOTEL, *FOLDERS]:
        os.makedirs(os.path.join(root, folder), exist_ok=True)
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w", encoding="utf-8") as out:
            out.write(text)
    recording(os.path.join(root, RECORDING))
    # Files before folders, deepest first: writing into a folder changes its date.
    items = [*FILES, RECORDING, *sorted(FOLDERS, key=lambda f: -f.count("/")), HOTEL]
    for index, name in enumerate(items):
        stamp(os.path.join(root, name), index % 19)


if __name__ == "__main__":
    main(sys.argv[1])

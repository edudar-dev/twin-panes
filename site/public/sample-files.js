// The made-up disk's sample files and the app's main shortcuts, shared by the current
// site's mock and page and by the concept.
const lines = (count, line) => Array.from({ length: count }, (_, i) => line(i)).join("\n") + "\n";
const two = n => String(n).padStart(2, "0");

export const SHELF_LIST_TXT = "Westerns, top shelf\nMaps, second shelf\nReturn what you borrow.\n";
export const ROOM_315_TXT = "Quiet side, view of the falls.\nExtra blanket in the wardrobe.\n";
export const STAFF_ROSTER_CSV = "name,desk,shift\n" + lines(18, i => `Clerk ${two(i + 1)},${["front", "bell", "kitchen"][i % 3]},${["day", "evening", "night"][i % 3]}`);
export const TRANSCRIPT_TXT = "Tape 0224, side A.\nStarted at 11:30, stopped at 11:52.\n\nTalked about the road in, the trees and lunch.\nThe pie gets four minutes of its own.\n\nTo do: label side B.\n";
export const WAKE_UP_CALLS_LOG = lines(60, i => `0${5 + i % 4}:${two(i * 7 % 60)} room ${201 + i * 3 % 90} answered`);
export const ROOM_SERVICE_JSON = '{"room":315,"guest":"D. Cooper","orders":[{"time":"07:15","item":"coffee","milk":false},{"time":"07:20","item":"grapefruit","halves":2},{"time":"07:22","item":"bacon","crisp":true}],"tip":4.25}\n';
export const GUEST_LEDGER_CSV = "room,guest,nights,rate\n101,M. Alder,2,48.00\n204,\"Pike, J. and family\",5,62.50\n209,S. Fern,1,48.00\n315,D. Cooper,14,40.00\n402,R. Heron,3,75.00\n";
export const HOUSEKEEPING_YAML = "# Second floor\nshift: morning\nrooms: [201, 204, 209]\nlinen:\n  sheets: 24\n  towels: 40\nquiet_hours: true\n";
export const KEY_CABINET_XML = "<cabinet><key room=\"101\" spare=\"yes\"/><key room=\"204\" spare=\"no\"/><key room=\"315\" spare=\"yes\"/></cabinet>\n";

export const FRONT_DESK_TOML = '# Night shift\n[desk]\nopen = true\nrooms = 40\ngreeting = "Good evening"\n\n[wake_up]\nfirst = "05:00"\nrings = 3\n';

/** An action, its Mac keys and its F-key. */
export const SHORTCUTS = [["View", "⌘Y", "F3"], ["Edit", "⌃⌘E", "F4"], ["Rename", "⌃⌘R", "F2"], ["Copy to the other panel", "⌃⌘C", "F5"], ["Move to the other panel", "⌃⌘M", "F6"], ["New folder", "⇧⌘N", "F7"], ["Move to Trash", "⌘⌫", "F8"], ["Delete permanently", "⌥⌘⌫", "⇧F8"]];

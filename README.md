# ReelSort

A Mac app that sorts videos, photos and sounds into folders and gives them sensible names, ready for editing in Premiere. It works out what each file is by looking and listening, entirely on your Mac.

```
Drop In/                          Sorted/
  C0001.mov                         Video/Talking Head/Talking-Head_Astronaut-In-Orange-Suit_001.mov
  C0003.mov                         Video/B-Roll/B-Roll_Rocky-Shoreline_001.mov
  IMG_0237.jpg           ->         Photos/Food/Cup-Of-Espresso/Cup-Of-Espresso_001.jpg
  IMG_0238.jpg                      Photos/Food/Cup-Of-Espresso/Cup-Of-Espresso_002.jpg
  audio001.caf                      Audio/SFX/Animals/SFX_Dog-Bark_001.caf
```

## Download

Get **ReelSort.zip** from the [latest release](https://github.com/CrazyDog559/ReelSort/releases/latest) and unzip it. It needs a Mac with Apple silicon and macOS 15 or later.

The app isn't notarized by Apple, so the first time you open it, allow it in System Settings › Privacy & Security.

## Using it

1. Open **ReelSort.app** and drag in your drop-in folder.
2. Click **Preview Sort**. Nothing has changed on disk yet.
3. Check the names. Click a file to play it, rename it or pick another folder. Renaming one photo or clip renames its look-alikes too.
4. Click **Copy** (or **Move**).

Add more files to the drop-in folder and sort again whenever you like.

## What it will and won't touch

- Only videos, photos and sounds in the drop-in folder are sorted. Premiere projects, documents and Premiere's own preview and auto-save folders are left alone.
- Files already in the sorted folder are never renamed, moved, replaced or deleted. New files continue the numbering.
- If you rename, move or delete a sorted file yourself, it stays that way.
- **Undo Last Sort** puts copies in the Trash and moved files back where they were.

ReelSort remembers what it has sorted in a hidden `.reelsort` folder inside the sorted folder. Keep it there, or the same files will be sorted a second time.

## Folders

| Video | Photos | Audio |
|---|---|---|
| Main Footage, Talking Head, Interview, B-Roll, Drone, Screen Recordings, Motion Graphics | Portraits, People, Animals, Food, Landscapes, Places, Objects, Screenshots, Graphics, Documents | Music, Voiceover, Ambience, and SFX by type |

Your own labels win: a clip in a folder called `B-Roll`, or a sound called `whoosh_03.wav`, is filed that way.

## Naming AI

| Option | Needs |
|---|---|
| Apple Intelligence (default) | macOS 27 with Apple Intelligence on |
| Ollama | [Ollama](https://ollama.com) running with a vision model |
| Basic | Nothing. Plainer names |

All three run on your Mac. Ollama's cloud models are left out of the list because they would upload your files.

## Limits

- Names and categories are good guesses, so check the preview. Uncertain ones are under **Worth a Look**.
- Formats macOS can't open, such as BRAW, R3D and some MXF and MKV files, are filed by name without being looked at.

## Building

Needs Xcode 27 or later.

```bash
./scripts/build-app.sh
```

This makes `ReelSort.app` in the project folder and `dist/ReelSort.zip`. Run the tests with `swift test`.

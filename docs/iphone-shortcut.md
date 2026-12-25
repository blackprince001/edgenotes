# Catch notes on your iPhone

EdgeNotes on your Mac watches a folder called `Inbox` inside your notes folder. Anything you save there becomes a note, so the Shortcut only has to save a file.

## Before you start

- Your Mac's notes folder is `EdgeNotes` in iCloud Drive (the default).
- EdgeNotes has run on the Mac at least once, which creates `EdgeNotes/Inbox`.
- On the iPhone, open the Files app and check that **iCloud Drive › EdgeNotes › Inbox** is there.

## How every save works

Each Shortcut below ends the same way:

1. Add **Format Date**. Format **Current Date**, choose **Custom**, and enter `yyyy-MM-dd HHmmss`.
2. Add **Set Name**. Name the thing you're saving with **Formatted Date**.
3. Add **Save File**. Turn **Ask Where to Save** off, tap the folder name, and pick **iCloud Drive › EdgeNotes › Inbox**.

The date keeps every file name different. Below, "save it" means these three steps.

## 1. New note (text, dictation or photo)

1. In Shortcuts, tap **+** and name it **EdgeNote**.
2. Add **Choose from Menu** with three items: **Type**, **Speak** and **Photo**.
3. Under **Type**, add **Ask for Input** (Text), then save it.
4. Under **Speak**, add **Dictate Text**, then save it.
5. Under **Photo**, add **Take Photo**, then save it.

Add it to your Home Screen or the Action button.

## 2. Share text and links

1. Make a new shortcut called **Send to EdgeNotes**.
2. Open its details (ⓘ) and turn on **Show in Share Sheet**.
3. In the **Receive** action at the top, allow only **Text**, **URLs** and **Safari web pages**.
4. Add **Text** and put **Shortcut Input** in it.
5. Save it.

## 3. Share photos and voice memos

1. Make a new shortcut called **File to EdgeNotes**.
2. Turn on **Show in Share Sheet**, and allow only **Images** and **Media**.
3. Save **Shortcut Input**.

## What you get

- Text: a short first line becomes the note's title.
- Photos and audio: a note with the file attached.

The note appears once iCloud has brought the file to your Mac and EdgeNotes is running. The file leaves `Inbox` after the note is safely written. Other kinds of file are left where they are.

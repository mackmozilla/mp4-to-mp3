# MP4 to MP3

Turn a video into an MP3 music file on your Mac. You can convert the whole video, or just the part you choose.

This works on Macs with Apple silicon and on Intel Macs, including a 2015 MacBook Pro, as long as the Mac is running **macOS Monterey 12** or newer.

## Download

[Download MP4 to MP3](https://github.com/mackmozilla/mp4-to-mp3/releases/latest/download/MP4-to-MP3.dmg)

If that link does not start a download, open the [latest release](https://github.com/mackmozilla/mp4-to-mp3/releases/latest) and click **MP4-to-MP3.dmg**.

## Install

1. Open the downloaded file. A window appears with the app and an Applications folder.
2. Drag **MP4 to MP3** onto the **Applications** folder.
3. You can close that window after the copy finishes. Drag it to the Trash if you like. The app stays in your Applications folder.
4. Open your **Applications** folder and double-click **MP4 to MP3**.

## The first time you open it

macOS may say it cannot open the app because it is from an unidentified developer. That message is normal for this download. You only have to do this once.

**Right-click**

1. In the Applications folder, **right-click** (or Control-click) **MP4 to MP3**.
2. Click **Open**.
3. Click **Open** again in the window that appears.

**If macOS still blocks it**

1. Open **System Settings**.
2. Click **Privacy & Security**.
3. Scroll until you see a message about **MP4 to MP3** being blocked.
4. Click **Open Anyway**, then **Open**.

On macOS Monterey, open **System Preferences**, click **Security & Privacy**, click the lock and enter your password if it asks, then click **Open Anyway**.

## Convert a whole video

1. Open **MP4 to MP3**.
2. Drag a video onto the window, or click **Open Video**. MP4, MOV, and M4V files work.
3. Leave the switch on **Whole video**.
4. The file name is filled in for you. Change it if you want. The file is always saved as an MP3.
5. The MP3 is saved in your **Music** folder. Click **Choose** for a different folder, or **Next to Video** to save it beside the video.
6. Pick a quality:
   - **128 kbps** makes a smaller file.
   - **192 kbps** is the usual choice.
   - **320 kbps** is the highest quality and makes a larger file.
7. Click **Convert to MP3**. A bar shows how far along it is. Click **Cancel** if you change your mind.
8. When it finishes, click **Show in Finder** to see the new MP3.

## Save only part of a video

1. Open a video the same way.
2. Click **Clip**.
3. Drag the two handles on the line to the start and the end you want. The picture follows the handle you are moving.
4. You can also type the times. `01:23.4` means 1 minute and 23.4 seconds. For a video longer than an hour, you can type `1:02:03.4`.
5. Click **Play selection** to hear just that part.
6. The file name ends with `_clip`. Change it if you want.
7. Click **Convert clip to MP3**. Only the selected part is saved.

## If something goes wrong

- **This file doesn't have an audio track** means the video is silent. There is no sound to turn into an MP3.
- If an MP3 with the same name is already in the folder, the app asks before replacing it.
- Click **Cancel** while the bar is moving if you want to stop. Nothing is saved.

The video stays on your Mac. The app does not upload it.

## For someone updating the app

You do not need this section to use MP4 to MP3.

The app is built by GitHub when a version tag such as `v1.0.0` is pushed. The workflow builds a universal app for macOS 12, signs it without a paid Apple developer account, and publishes `MP4-to-MP3.dmg`. MP3 encoding is done by a static FFmpeg binary (with LAME) that the workflow compiles and places inside the app. FFmpeg and LAME license texts are in the app's Licenses folder and described in `Resources/ThirdPartyNotices.txt`.

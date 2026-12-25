# Public word recordings

The optional `command-fixtures.sh` test uses existing American English pronunciations from Wikimedia Commons. The manifest pins a SHA-256 digest and upload path for each file. The app and its update archives contain none of these recordings.

The script converts the original Ogg files to mono, 16 kHz, 16-bit PCM under `.bench/public-words` with FFmpeg. The benchmark joins the words of a phrase in memory and separately tests reduced level and shortened starts. The recorded words come from separate utterances and one speaker, so these tests are limited to recognition and classification on this material. The applicable [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) terms also apply to adapted CC BY-SA audio.

| Original and source | Credit | License |
| --- | --- | --- |
| [En-us-bullet.ogg](https://commons.wikimedia.org/wiki/File:En-us-bullet.ogg) | Dvortygirl (uploaded by Dvortybot) | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-colon.ogg](https://commons.wikimedia.org/wiki/File:En-us-colon.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-comma.ogg](https://commons.wikimedia.org/wiki/File:En-us-comma.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-continue.ogg](https://commons.wikimedia.org/wiki/File:En-us-continue.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-delete.ogg](https://commons.wikimedia.org/wiki/File:En-us-delete.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-hello.ogg](https://commons.wikimedia.org/wiki/File:En-us-hello.ogg) | Dvortygirl | Public domain |
| [En-us-line.ogg](https://commons.wikimedia.org/wiki/File:En-us-line.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-mark.ogg](https://commons.wikimedia.org/wiki/File:En-us-mark.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-new.ogg](https://commons.wikimedia.org/wiki/File:En-us-new.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-paragraph.ogg](https://commons.wikimedia.org/wiki/File:En-us-paragraph.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-period.ogg](https://commons.wikimedia.org/wiki/File:En-us-period.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-point.ogg](https://commons.wikimedia.org/wiki/File:En-us-point.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-question.ogg](https://commons.wikimedia.org/wiki/File:En-us-question.ogg) | Dvortygirl (attributed by Commons) | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-scratch.ogg](https://commons.wikimedia.org/wiki/File:En-us-scratch.ogg) | Dvortygirl | Public domain |
| [En-us-thanks.ogg](https://commons.wikimedia.org/wiki/File:En-us-thanks.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [En-us-that.ogg](https://commons.wikimedia.org/wiki/File:En-us-that.ogg) | Dvortygirl | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |

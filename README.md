<p align="center"><img src="docs/icon.png" width="128" alt="Media Kit"></p>

# Media Kit

**Baixe e converta mídia no Mac, sem complicação.** Feito para quem trabalha com foto e vídeo.
*Download and convert media on your Mac, the easy way. [English below](#english).*

- **Baixar:** cole um link do YouTube, Instagram, TikTok e [muitos outros sites](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md) e salve como:
  - Vídeo MP4 (H.264) — abre em qualquer editor (Premiere, Final Cut, DaVinci, CapCut)
  - Vídeo na melhor qualidade (até 4K)
  - Só o áudio, em MP3 ou WAV
- **Converter:** arraste arquivos para a janela (ou para o ícone no Dock):
  - Fotos: HEIC do iPhone, RAW, PNG, TIFF… → **JPEG** ou **PNG** (mantém os metadados)
  - Áudio: WAV, AIFF, M4A, FLAC… → **MP3 320 kbps**, **WAV 24 bits/48 kHz** ou **M4A**
  - Vídeo: MOV, MKV, AVI… → **MP4 H.264**, **ProRes Proxy** (para edição) ou só o áudio
  - O arquivo convertido fica ao lado do original; nada é enviado para a internet.

## Requisitos

- macOS 14 (Sonoma) ou mais novo, em Mac com Apple silicon (M1 ou mais novo).

## Como instalar

1. Baixe o **`MediaKit-0.1.1.dmg`** na página de [Releases](https://github.com/kaymonrayone-coder/media-kit/releases/latest).
2. Abra o DMG e arraste o **Media Kit** para a pasta **Aplicativos**.
3. **Primeira abertura:** o app ainda não é assinado com uma conta de desenvolvedor da Apple, então o macOS
   avisa que não pode verificá-lo. Para liberar (só uma vez):
   - Abra o Media Kit e feche o aviso.
   - Vá em **Ajustes do Sistema › Privacidade e Segurança**, role até o fim e clique em **Abrir Mesmo Assim**.
4. Na primeira abertura, o Media Kit baixa as ferramentas que usa (cerca de 140 MB) das fontes oficiais
   e confere o SHA-256 de cada arquivo antes de instalar.

Quer conferir o download? O SHA-256 do DMG está na página da release (`MediaKit-0.1.1.dmg.sha256`):

```bash
shasum -a 256 ~/Downloads/MediaKit-0.1.1.dmg
```

### Compilar a partir do código

Precisa só das Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/kaymonrayone-coder/media-kit.git
cd media-kit
./scripts/build-app.sh          # gera build/Media Kit.app
./scripts/make-dmg.sh           # opcional: gera build/MediaKit-<versão>.dmg
```

## Como funciona

O Media Kit é uma interface simples para ferramentas livres consagradas:

| Ferramenta | Para quê | De onde vem |
|---|---|---|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | baixar vídeos | release oficial no GitHub, conferida com o `SHA2-256SUMS` da própria release |
| [ffmpeg / ffprobe](https://ffmpeg.org) | converter áudio e vídeo | build para Apple silicon de [Martin Riedl](https://ffmpeg.martin-riedl.de), versão fixa com SHA-256 no código |
| [deno](https://github.com/denoland/deno) | permite ao yt-dlp ler o YouTube | release oficial no GitHub, versão fixa com SHA-256 no código |
| macOS (ImageIO) | converter fotos | já vem no sistema |

As ferramentas ficam em `~/Library/Application Support/MediaKit/bin`. Se um site parar de funcionar,
use **Media Kit › Ajustes › Atualizar yt-dlp**.

## Uso responsável

Baixe apenas conteúdo seu, de domínio público ou que você tem permissão para usar.
Respeite os direitos autorais e os termos de uso de cada site.

## Licença

MIT. As ferramentas externas têm suas próprias licenças (yt-dlp: Unlicense; ffmpeg: GPL; deno: MIT);
elas não são distribuídas junto com o Media Kit, e sim baixadas pelo próprio usuário na primeira abertura.

---

## English

Media Kit is a small native Mac app for people who work with photos and video:

- **Download** from YouTube, Instagram, TikTok and many other sites as an editor-friendly MP4 (H.264),
  best quality, or audio only (MP3/WAV).
- **Convert** by drag and drop: iPhone HEIC/RAW photos to JPEG or PNG; audio to MP3, WAV or M4A;
  video to MP4 (H.264), ProRes Proxy, or audio only. Files are converted locally, next to the originals.

Requires macOS 14+ on Apple silicon. Download the DMG from
[Releases](https://github.com/kaymonrayone-coder/media-kit/releases/latest) and drag the app to Applications.
The app is not notarized yet: on first open, go to System Settings › Privacy & Security and click
**Open Anyway**. To build from source: `./scripts/build-app.sh` (Command Line Tools only).
On first launch it downloads yt-dlp, ffmpeg/ffprobe and deno from their official sources and verifies
each file's SHA-256. The interface follows your Mac's language (English or Brazilian Portuguese).

Only download content you own or have permission to use. Licensed under MIT.

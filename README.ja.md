# guix-keyforge

[English](README.md) | 日本語

個人の OpenPGP 鍵をオフラインで管理するための Guix System Live ISO です。
主鍵はオフラインで保管し、日常用 PC には Git 署名、SSH 認証、復号に使う副鍵だけを移します。

![主鍵は保管用とバックアップ用だけに保存し、日常用 PC には移送用 USB だけを接続する](diagrams/drives.ja.svg)

**初めて使う方**　[準備と起動](#start) → [鍵の作成](#create) → [書き出し](#export) → [バックアップの検証](#verify) → [日常用 PC](#daily)

| 目的 | 手順 | 起動用以外に用意する USB |
| --- | --- | --- |
| 保管用 USB が壊れた・見当たらない | [復元する](#restore) | バックアップ用と復元先 |
| 副鍵が漏えいした | [直ちに失効させる](#compromised) | 保管用・バックアップ用・移送用 |
| 期限が近い、期限が切れた | [期限を延ばす](#renew) | 保管用・バックアップ用・移送用 |
| 複数の鍵をまとめて保存したい | [一括保存する](#backup) | 保管用・バックアップ用 |
| 新しい PC に移行したい | [副鍵を書き出す](#export) | 保管用・移送用 |
| 鍵を世代交代したい | [副鍵を交換](#rotate) / [主鍵を移行](#primary) | 保管用・バックアップ用・移送用 |

[管理名と鍵の選択](#profiles) · [パスフレーズ変更](#passphrase) · [終了前の確認](#finish) · [自動テスト](#tests)

<a id="start"></a>

## 01　USB の準備と起動

**日常用 PC に接続するのは移送用 USB だけです。** 冒頭の図は `daily` を書き出す場合の例です。

| 画面の表示 | 用途 | 中身 |
| --- | --- | --- |
| 起動用 | オフライン環境を起動 | Live ISO |
| `vault` | 鍵の作成・更新 | 主鍵と副鍵 |
| `backup` | 保管用とは別の場所で保管 | 鍵一式と失効証明書 |
| `transfer` | 日常用 PC へ移送 | 選んだ書き出しファイル |

[起動用 USB を作成](#write-iso) → オフラインで起動 → [データ用 USB を初期化](#initialize)

起動用には ISO を直接書き込みます。保管用・バックアップ用・移送用は、ディスク全体を LUKS2 で暗号化し、その中に ext4 を作成します。

<details>
<summary>端末用のテキスト図</summary>

```text
[起動用 USB] -> [オフラインの Live 環境]
                  |
                  +-- [保管用 USB] 主鍵と副鍵
                          |
                          +-- 鍵一式と失効証明書 --> [バックアップ用 USB]
                          |
                          +-- 公開鍵と秘密副鍵 ----> [移送用 USB]
                                                       |
                                                       v
                                                   [日常用 PC]
```

</details>

![ISO を作成し、有線・無線のネットワークを切断してから USB で起動する](diagrams/boot.ja.svg)

### ビルド用の PC で

Guix が使える環境でリポジトリのルートから実行します。初回はネットワーク接続が必要な場合があります。

```sh
iso=$(guix time-machine -C channels.scm -- system image -t iso9660 system.scm)
ls -lh "$iso"
```

<a id="write-iso"></a>

### 【起動用】Linux で USB に ISO を書き込む

> **書き込み先のデータは失われます。** 接続するのは **起動用 USB だけ** です。保管用・バックアップ用・移送用 USB を外します。以下はビルド時と同じ Bash で実行します。

1. 起動用 USB を挿す前後で次の一覧を比較し、増えたディスクの容量・型番・シリアル番号を確認します。ISO より大きく、消去してよい USB を使います。

```sh
lsblk -o PATH,TYPE,TRAN,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS
```

2. 自動マウントされたパーティションがあれば、一つずつアンマウントします（例：`sudo umount /dev/sdX1`）。一覧を再確認し、対象とその配下のマウント先がすべて空であることを確認します。
3. 次の入力欄には、確認した **ディスク全体** のパスを入力します（例：`/dev/sdX`）。末尾に番号の付くパーティションは指定しません。

```sh
read -r -p 'Boot USB disk: ' usb
lsblk -o PATH,TYPE,TRAN,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS "$usb"
```

4. 表示されたディスクが起動用 USB であることを再確認してから、次のブロックを実行します。処理中は USB を抜き差ししないでください。

```sh
(
  set -eu
  command -v cmp >/dev/null || { echo "Install diffutils first" >&2; exit 1; }
  test -s "$iso" && test -f "$iso" || exit 1
  test -b "$usb"
  test "$(lsblk -dnro TRAN,TYPE,RO "$usb")" = 'usb disk 0'
  seq=$(cat "/sys/class/block/$(basename "$(realpath "$usb")")/diskseq")
  test -n "$seq"
  bytes=$(stat -Lc %s "$iso")
  test "$(sudo blockdev --getsize64 "$usb")" -ge "$bytes"
  read -r -p "Type ERASE $usb to overwrite it: " answer
  test "$answer" = "ERASE $usb"
  mounts=$(lsblk -nro MOUNTPOINTS "$usb")
  test -z "$mounts"
  types=$(sudo lsblk -nro FSTYPE "$usb")
  case "$types" in *crypto_LUKS*) echo 'Refusing LUKS media' >&2; exit 1 ;; esac
  test "$(cat "/sys/class/block/$(basename "$(realpath "$usb")")/diskseq")" = "$seq"
  sudo dd if="$iso" of="$usb" bs=4M conv=fsync,nocreat status=progress
  sudo cmp -n "$bytes" "$iso" "$usb"
  echo 'Boot USB verified'
)
```

5. `Boot USB verified` が表示されたら安全に取り外します。表示されなかった場合はエラーと書き込み先を確認します。起動する PC のブートメニューでこの USB を選びます。

### Live USB で起動するたびに

ネットワークケーブルを抜き、無線をオフにして起動します。`root` でログインし、キーボード配列と UTC の日時を確認します。

```sh
unset HISTFILE
date -u
cd /etc/keyforge/scripts
lsblk -o PATH,TRAN,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS
```

- 日時が違う場合は `date -u -s 'YYYY-MM-DD HH:MM:SS'` で修正します。画面の案内は英語で、入力例は米国配列です。
- 手引きは `less /etc/keyforge/README.ja.md` で開きます。日本語が表示できない場合は `less /etc/keyforge/README.md` を使います。
- 信頼できる媒体だけを使い、容量・シリアル番号・UUID を記録と照合して番号で選びます。処理中は抜き差ししないでください。

> **秘密情報の入力**
> パスフレーズは pinentry または cryptsetup の専用プロンプトだけに入力します。録画やシェルのトレースは避け、LUKS と鍵のパスフレーズは媒体を失っても復旧できるよう別途保管してください。

鍵操作では Live 環境の `pinentry-tty` を使用します。`No pinentry` が出た旧版からは起動用 USB だけを更新してください。保管用 USB の再初期化や既存鍵の作り直しは不要です。

### 続けて作業する場合

`/etc/keyforge/scripts` で `bash menu.sh` を実行します。`list` で保管用 USB を開き、`create` で作成、`backup` で保存、`all` で一括保存します。USB は初回のみ番号で選択してロックを解除します。候補が一つなら Enter だけで選べます。取り外すまで、同じ USB の再選択は不要です。

保管用 USB を開いた状態で同じメニューからバックアップ用 USB を選ぶと、保管用 USB の LUKS パスフレーズを一度だけ自動で試します。パスフレーズが異なる場合やキャッシュの期限が切れた場合は、バックアップ用 USB のパスフレーズを入力してください。専用エージェントが保管用のパスフレーズをメモリ内に最長 30 分間保持し、試行後またはメニュー終了時に破棄します。移送用 USB、初期化、個別スクリプトの実行には流用しません。既存の USB のパスフレーズは変更されません。

`gpg-agent` は管理名ごとにパスフレーズをメモリに保持し、最長 30 分間再利用します。途中で使っても制限時間は延びません。スクリプトはパスフレーズをファイルに保存しません。別の鍵を使うときや秘密鍵を書き出すとき、独立した環境で復元を検証するときは、再入力を求められることがあります。`quit` またはメニューのタイムアウトで保管用 USB のエージェントを停止します。パスフレーズを変更した場合は、バックアップの前に対象のエージェントを停止します。

**取り外す前に `eject` で対象を閉じ、離席前には `quit` で終了してください。** [電源を切る手順](#finish)も確認してください。個別にスクリプトを実行した場合は、毎回 USB をアンマウントして LUKS を閉じます。

| 操作 | 入力方法 |
|---|---|
| USB の一覧 | `lsblk` でデバイス名、シリアル番号、UUID、マウント先などを表示します。ロックは解除しません。 |
| 番号で選択 | USB、管理名、バックアップの世代、書き出し方法は一覧の番号で選べます。候補が一つの場合や、書き出しを省略する場合は Enter だけで進めます。 |
| 入力補完 | `Tab` キーでコマンドや既存の管理名、暗号方式などを補完します。候補が複数ある場合は一覧が表示されます。例：`cr` → `Tab` → `create` |
| 履歴を呼び出す | `↑` / `↓` キーでメニューのコマンドや、現在の操作で選んだ項目を呼び出せます。履歴はメモリ内だけに保持し、パスフレーズや確認用の入力は記録しません。 |
| 入力を訂正する | `Ctrl+U` でカーソルの左側を消します。プリセットや暗号方式を間違えた場合は、その場で選び直せます。 |
| 操作を中止する | `Ctrl+C` で現在の入力や操作を中止してメニューに戻ります。USB は開いたままです。すでに保存された変更は元に戻りません。 |
| 終了する | `quit` で USB を閉じます。`Action` で入力を待つ時間は 30 分です。操作中やパスフレーズ入力中にこの制限は適用されません。 |

GPG のパスフレーズと、メニューの `LUKS vault` は pinentry で入力します。入力の制限時間は 30 分です。cryptsetup で直接ロックを解除する場合、入力時間の制限はありません。パスフレーズを間違えた場合は再入力してください。主鍵の生成に失敗し、鍵が残っていない場合は、`RETRY` と入力すると同じ設定で再試行できます。鍵の一部が残った場合は `list` で確認してください。

作成を途中で取り消すと、その操作で新しく作った空の管理ディレクトリを削除します。鍵や不明なファイルがある場合は削除しません。`list` で状態を確認してください。

<a id="initialize"></a>

### 【データ用】Live 環境で USB を LUKS2 と ext4 で初期化する（初回のみ）

> **選んだ USB のデータは失われます。** 既存の保管用・バックアップ用 USB は初期化しないでください。接続したままでも作業できます。見分けにくい場合は対象以外のデータ用 USB を先に `eject` で閉じ、取り外します。

1. メニューで `init` を選びます。単独で実行する場合は `/etc/keyforge/scripts` で `bash initialize-storage.sh` を実行します。
2. 用途を `vault`（保管）、`backup`（バックアップ）、`transfer`（移送）から選びます。容量・型番・シリアル番号を照合し、対象を番号で選びます。挿し直すとデバイス名が変わることがあります。
3. 表示された確認文を入力します。例えば移送用が `/dev/sdX` の場合は `ERASE transfer /dev/sdX` です。空のまま Enter で中止します。
4. LUKS パスフレーズを 2 回入力します。一致しなければその場で 2 回入力し直します。作成後、ext4 を作るためにもう一度入力して開きます。`Ready:` と `closed` を確認して UUID を記録します。LUKS 作成後に中断したら初期化を繰り返さず、`lsblk` で確認します。

未マウントで書き込み可能な USB が対象です。署名も区画もないディスク、全体または MBR の第 1 区画だけが FAT/exFAT のディスクを使えます。診断用 USB などで MBR が 2 区画の場合、第 1 区画が署名なしまたは FAT、第 2 区画が FAT のものに限ります。既存の LUKS、ISO、GPT は対象外です。`I/O error` が繰り返し出る媒体には鍵を書き込まず、別の USB を使ってください。

### USB ポートが 3 つの場合

起動用と保管用を挿したまま、残りの 1 ポートで作業できます。

1. `all` で一括保存します。鍵作成直後などに書き出しを聞かれたら、いったん `skip` を選びます。
2. `eject` → `backup` を選び、**`Safe to unplug` が出てから**バックアップ用を抜きます。`DO NOT UNPLUG` が出たらファイルを閉じて再試行します。保管用のロック解除状態と GPG のキャッシュは維持されます。
3. 移送用を挿し、初回だけ `init` → `transfer` で準備します。`send` → `daily` で各管理名の `export.*/管理名/` に公開鍵と秘密副鍵を書き出します。1 件だけなら `export` を使います。
4. `eject` → `transfer` で閉じます。取り込みは日常用 PC で管理名ごとに行い、確認後は不要な秘密副鍵のコピーを残さないでください。

移送用の LUKS パスフレーズは日常用 PC でも入力するため、保管用・バックアップ用・主鍵とは別にします。例として、7,776 語の辞書から独立に無作為抽出した 6〜8 語を使えます。

### 鍵とバックアップを確認する

| 操作 | 内容 |
| --- | --- |
| `list` | `sec` は秘密主鍵、`ssb` は秘密副鍵、`sec#` は秘密主鍵の本体がない状態です。公開鍵の一覧では `pub` と `sub` を使います。保護状態は `protected`、`unprotected`、判定できなければ `unknown` です。 |
| `subpass` | 管理名を選び、副鍵を 1 本または `all` で選びます。`CHANGE` で確認後、各副鍵の新しいパスフレーズを入力します。空にして警告に同意すると、その秘密副鍵を入手した人はパスフレーズなしで使えます。主鍵は変わりません。途中で中止しても変更済みの副鍵は元に戻りません。`list` で確認し、バックアップと日常用のコピーを更新します。 |
| `backups` | 作成時に復元検証を通った世代（名前に UTC 日時を含む）と、未完了の `.pending.*`（最終更新日時）を区別します。現在も復元できるかは `verify` で確認します。 |
| `discard` | 未完了分だけを 1 件ずつ削除します。秘密鍵の唯一のコピーかもしれません。別のバックアップを検証してから `DELETE pending` で確定します。 |
| `profiles` | `remove` で空の管理名を削除します。データがあれば保管用の `retired/` に退避します。退避中は一括保存・書き出しの対象外です。`recover` で元に戻せます。同名の管理名には上書きしません。 |

フィンガープリントは鍵の照合に使います。Keygrip は GnuPG が公開鍵の情報から算出し、エージェントで鍵を特定する識別子です。どちらもパスフレーズではありません。

<a id="create"></a>

## 02　鍵を作成する

![主鍵で署名・SSH 認証・復号の各副鍵を管理する](diagrams/keys.ja.svg)

主鍵は副鍵を証明します。副鍵は用途ごとに独立しているので、署名用の鍵を交換しても SSH 認証用の鍵はそのまま使えます。

保管用とバックアップ用の USB を用意し、Live 環境の `/etc/keyforge/scripts` で実行します。

```sh
bash create-key.sh
```

| 入力する項目 | 入力例 | 意味 |
| --- | --- | --- |
| New key name | `personal-2027` | 未使用の管理名 |
| Preset | `personal` | 用途に応じて明示的に選択 |
| Name &lt;email&gt; | `Alice <alice@example.org>` | 公開鍵に記録するユーザー ID（UID） |
| Primary validity | `2y` | 空欄で 2 年、`0` で無期限 |
| Subkey validity | `1y` | 空欄で 1 年 |

### Guix 用と個人用を分ける

`create-key.sh` を別々の管理名で 2 回実行します。管理名とプリセットは別の項目です。利用者は 2028 年までに暗号方式と移行計画を見直してください。

| プリセット | 主鍵 [C] | 署名 [S] | SSH [A] | 暗号化 [E] |
| --- | --- | --- | --- | --- |
| `guix` | RSA-4096 | RSA-4096 | なし | なし |
| `personal`（試験用） | P-521 | P-521 | P-521 | ML-KEM-1024 ＋ P-521 |
| `custom` | 個別指定 | 個別指定 | 個別指定 | 個別指定 |

`custom` では各用途に `rsa4096`、`nistp384`、`nistp521`、`curve25519`（別名 `ed25519`）を指定できます。副鍵は `none` で省略でき、暗号化には `hybrid` も使えます。方式名をプリセットに指定すると全用途にその方式を使います。固定版 Guix は P-384 / P-521 の署名を検証できません。

> **個人用の実鍵生成は保留中です。** 固定版は GnuPG 2.5.21 です。[後続版の変更履歴](https://lists.gnupg.org/pipermail/gnupg-announce/2026q4/000518.html)に複合鍵の Kyber 部分の保護に関する修正があります。実運用の前に更新と再検証が必要です。耐量子方式を使うのは暗号化だけです。YubiKey 5 の OpenPGP 機能では対応する機種の署名・認証用スロットに P-521 を格納できます。ハイブリッド復号は PC で行います。カード転送と外部サービスの互換性は未検証です。

従来の P-521 暗号化が必要な場合は、独立した主鍵を `nistp521` で作成します。同じ主鍵に両方式の暗号化副鍵を追加する操作は拒否されます。同じデータを従来方式の宛先にも送ると、そちらの鍵だけで復号できるため、併用しないでください。

**完了の目印**　主鍵のフィンガープリントを全桁記録し、バックアップの検証結果 `Verified` と世代名が表示されるまで待ちます。続いて書き出しを選びます。

<a id="profiles"></a>

### 複数の主鍵から選ぶ

![同じ UID の主鍵も管理名ごとに分離し、バックアップから一件だけ復元できる](diagrams/profiles.ja.svg)

管理名は保管用 USB の中だけで使うラベルです。先頭は半角英数字、全体は半角英数字と `-`、`_` の 1〜32 文字です。主鍵ごとに `keys/管理名/gnupg` を使います。旧形式の `gnupg` は予約名 `legacy` で選べるため、移動は不要です。

既存の鍵を操作するときは、主鍵のフィンガープリントを手元の記録と照合し、一覧から番号で管理名を選びます。フィンガープリントの再入力は不要です。同じ名前とメールアドレス（UID）でも別の主鍵を持てます。UID だけで本人確認をしないでください。

<a id="export"></a>

## 03　ファイルを書き出す

![public.asc と id.pub は公開可能。daily.asc は自分の日常用 PC だけに移す](diagrams/exports.ja.svg)

初回は作成直後に選択します。日常用 PC で使う場合は `daily` を選びます。再度書き出す場合は `bash export-key.sh` を実行します。

| 選択肢 | 書き出す内容 |
| --- | --- |
| `public` | 公開鍵 `public.asc` |
| `daily` | 公開鍵 `public.asc` と全秘密副鍵 `daily.asc` |
| `ssh` | SSH 公開鍵 `id.pub` |
| `skip` | 書き出しを省略 |

**公開してよいのは `public.asc` と `id.pub` だけです。** 公開鍵を受け渡すときは、別の経路でフィンガープリントを照合してください。

<a id="daily"></a>

## 04　日常用 PC で使う

> **移送用 USB だけを接続します。** `daily.asc` には秘密副鍵が入っています。第三者に渡さないでください。

### 取り込みと確認

移送用 USB の `export.*` ディレクトリで実行します。

```sh
gpg --import public.asc daily.asc
gpg -K
```

![主鍵は sec#、秘密副鍵は ssb と表示される例](diagrams/check.ja.svg)

対象の主鍵の行が **`sec#`** で始まり、記録したフィンガープリントと一致することを確認します。**`sec` と表示されたら作業を中断**し、主鍵の秘密部分が日常用 PC に保存されていないか確認してください。

### Git 署名

リポジトリごとに、対象の署名副鍵のフィンガープリントを全桁指定し、末尾の `!` を残します。Guix チャンネルでは `guix` の署名副鍵を使い、認証設定にも実際の署名者のフィンガープリントを指定します。

```sh
gpg --with-subkey-fingerprint -K
git config --local gpg.format openpgp
git config --local user.signingkey 'SIGNING_SUBKEY_FINGERPRINT!'
git commit -S
git verify-commit HEAD
```

### ハイブリッド暗号化の確認

テスト用ファイルと `ky1024_nistp521` 副鍵の完全なフィンガープリントを指定します。従来方式ではハイブリッド暗号化の検証ができないため、失敗した場合はそこで中止してください。

```sh
gpg --no-options --require-pqc-encryption -r 'ENCRYPTION_SUBKEY_FINGERPRINT!' -o sample.gpg -e sample
gpg -o recovered -d sample.gpg
cmp sample recovered
```

### SSH 認証

gpg-agent の `enable-ssh-support` を有効にし、認証副鍵の keygrip を `sshcontrol` に登録します。次の出力と、`ssh` で書き出した `id.pub` を照合します。

```sh
export SSH_AUTH_SOCK="$(gpgconf --list-dirs agent-ssh-socket)"
ssh-add -L
```

<a id="backup"></a>

## 05　バックアップと復元

| 目的 | コマンド | 完了の目印 |
| --- | --- | --- |
| 選んだ主鍵と副鍵を保存 | `bash backup-key.sh` | `Verified` と世代名 |
| 全主鍵を一括保存 | `bash backup-key.sh --all` | `Verified set:` と `all-…` |
| 復元できるか試す | `bash verify-backup.sh` | 一時復元と照合が正常終了 |
| 保管用 USB に復元 | `bash restore-key.sh` | 復元した鍵の一覧 |

`all` を選ぶと、保管用 USB の鍵を一括保存します。全件の検証に成功して初めて `all-…` が確定します。鍵の作成・更新に伴う自動保存は選択中の主鍵と副鍵だけです。全件の最新版が必要なら一括保存を再実行します。

書き出しや検証中に GnuPG がパスフレーズの誤りを検出したら、pinentry で再入力してください。不完全な出力を破棄し、失敗した処理だけをやり直します。鍵の更新でファイルがすでに変更されている場合は、`list` で状態を確認してください。

**バックアップ全体を非公開にしてください。** `.pending.` で始まるディレクトリは未検証です。チェックサムは破損の検出に使います。

![一時復元や指紋の照合に失敗したら中止。検証だけなら新しい保管用 USB は不要](diagrams/recovery.ja.svg)

<details>
<summary>端末用のテキスト図</summary>

```text
[バックアップ用 USB] 世代を選択
        |
        v
[一時環境に復元して検証] -- 失敗 --> 中止
        |
        v
[記録した主鍵のフィンガープリントと照合] -- 不一致 --> 中止
        |
        +-- verify-backup.sh --> 検証完了
        |
        +-- restore-key.sh ----> [未使用の管理名]
                                         |
                                         v
                                 過去の署名を検証
                                 過去の暗号文を復号
```

</details>

<a id="verify"></a>

### 保管用 USB を外して検証する

1. 起動用のほかにバックアップ用 USB だけを用意し、`bash verify-backup.sh` を実行します。
2. 保存日時（UTC）を確認し、検証したい世代を番号で選びます。`all-…` の場合は、その中の管理名を一つ選びます。旧形式の単独バックアップも使えます。
3. 一時復元した主鍵のフィンガープリントを記録と照合します。検証に失敗した場合や、一致しない場合は中止します。

失効証明書は検証用の鍵束だけに適用します。`Round trip skipped` は有効な暗号化鍵がなく、暗号化・復号の試験を省略した（署名は別途検証する）という意味です。

<a id="restore"></a>

### 保管用 USB の紛失・故障から復旧する

1. バックアップ用 USB と、[準備済みの復元先](#initialize)を用意します。元の保管用 USB は不要です。
2. `bash restore-key.sh` を実行し、上と同じ手順で世代を選び、フィンガープリントを照合します。
3. 復元先を確認して未使用の管理名を入力します。既存の管理名は上書きできません。
4. 復元した鍵で過去の署名を検証し、以前の暗号文を復号します。複数の主鍵が必要な場合は管理名ごとに繰り返します。

復元しても紛失した鍵は失効しません。[副鍵の漏えい](#compromised)や[主鍵の漏えい](#primary)が疑われる場合は別途対応してください。

<a id="maintenance"></a>

## 06　鍵の更新と世代交代

<a id="renew"></a>

### 有効期限を延長する

`bash renew-key.sh` で主鍵の番号を一つ、または副鍵の番号を空白区切りで入力し、現在からの有効期間を指定します。主鍵の期限が切れている場合は、先に主鍵を延長します。

<a id="rotate"></a>

### 副鍵を追加・交換する

![通常は新しい副鍵を確認してから旧副鍵を失効させる。漏えい時は直ちに失効させる](diagrams/rotation.ja.svg)

> **ハイブリッド暗号化副鍵の交換**　固定版では、同じ主鍵にこの副鍵が 2 本あると秘密鍵の書き出しに失敗します。失効済み・期限切れの副鍵も数に含め、2 本目の追加を拒否します。[新しい主鍵に移行](#primary)し、旧鍵は復号用に保管してください。

1. `bash add-subkey.sh` で方式と用途を選びます。署名は `sign`、認証は `auth`、暗号化は `encr` です。
2. 新しい鍵を配布し、日常用 PC で使えることを確認します。
3. `bash revoke-subkey.sh` で旧副鍵を指定し、理由を選択します。対象を再確認して `REVOKE` と入力します。過去の復号用に古い秘密副鍵も残します。

<a id="compromised"></a>

### 副鍵が漏えいしたとき

> **失効は取り消せません。** 新しい副鍵の準備を待たず、`bash revoke-subkey.sh` で漏えいした副鍵を番号で指定します。理由 `2` を選び、対象を確認して `REVOKE` と入力します。

更新後の公開鍵を再配布します。SSH 認証鍵の場合はサーバーの `authorized_keys` から該当する旧鍵も削除してください。

<a id="primary"></a>

### 主鍵を計画的に切り替える

旧鍵が有効で安全なうちに新しい主鍵を作成し、両方のバックアップを検証します。Live 環境で保管用と移送用の USB を接続し、`bash transition-key.sh` を実行します。新旧の主鍵を照合し、声明の内容と旧鍵から新鍵への順序を確認して `y` と入力します。漏えい時はこの手順を使わず、失効手順に従います。

移送用の `transition.*` にある公開鍵と声明、署名の計 5 ファイルを配布します。受け手は、配布元とは別の経路で確認した旧鍵と新鍵のフィンガープリントを照合し、両方の署名を確認します。Git と SSH の設定を更新し、過去の復号用に旧秘密鍵をオフラインで保管します。

```sh
gpg --import old.asc new.asc
gpg --verify old.sig transition.txt
gpg --verify new.sig transition.txt
```

**旧主鍵の漏えいが疑われる場合**は、旧鍵の署名を根拠にせず、信頼できる別経路で本人確認をやり直してください。`revoke-subkey.sh` の対象は副鍵だけです。

<a id="passphrase"></a>

### パスフレーズを変更する

`bash change-passphrase.sh` は秘密鍵のパスフレーズを変更します。過去のバックアップ、移送済みのコピー、LUKS のパスフレーズは変わりません。

<a id="finish"></a>

## 07　終了前の確認

更新後の保存や書き出しに失敗しても、保管用 USB には変更が残ります。鍵の状態を確認し、必要に応じて `bash backup-key.sh` と `bash export-key.sh` を再実行します。

- [ ] 変更した鍵のバックアップを検証した。
- [ ] 期限や副鍵の変更を反映した公開鍵を再配布し、必要な副鍵と SSH の設定を更新した。

1. メニューを使用している場合は、`Action` に `quit` と入力します。`Closing drives...` は終了処理の開始を示します。シェルのプロンプトに戻るまで待ちます。
2. `lsblk -o PATH,TYPE,FSTYPE,MOUNTPOINTS` を実行します。データ用 USB の `MOUNTPOINTS` が空で、配下に `TYPE` が `crypt` の行がないことを確認します。LUKS を閉じた後も `FSTYPE` には `crypto_LUKS` と表示されます。終了処理でエラーが発生した場合や、マウントまたは LUKS の解除が完了していない場合は、USB を取り外さずに原因を確認してください。
3. Live 環境の root シェルで次のコマンドを順に実行します。

   ```sh
   sync
   halt
   ```

4. 電源が完全に切れた後、起動用を含むすべての USB を取り外してください。

**終了時に `DO NOT UNPLUG` と表示されたら**、USB は抜かずに、別のコンソールで開いているファイルを閉じ、そのコンソールで `cd /` を実行してください。元の画面では自動的に再試行します。案内が出ているときは Enter キーですぐに再試行できます。終了処理中の Ctrl+C は無視されます。`LEAVE` を入力すると、媒体が開いたまま再試行を打ち切ります。

**`Already unlocked` と表示された場合**は、元のメニューに戻り `quit` で終了してください。元のメニューがない場合は、USB を接続したまま Live 環境を正常にシャットダウンし、起動し直してください。保管用 USB の再初期化は不要です。

<a id="tests"></a>

## 開発者向けの自動テスト

![元の保管用 USB を取り外して再起動し、バックアップから復元して過去の署名と暗号文を検証する](diagrams/vm.ja.svg)

VM では、最初の起動時に作った署名と暗号文を、復元後の鍵で検証・復号できるか確かめます。元の保管用 USB は 2 回目の起動には接続しません。

リポジトリのルートで実行します。`tests/run.sh` は `/dev/shm` に一時ディレクトリを作り、使い捨ての鍵で検証します。

    guix shell bash coreutils gnupg gawk sed grep diffutils shellcheck git openssh python pinentry-tty -- bash tests/run.sh
    bash tests/image.sh
    iso=$(guix time-machine -C channels.scm -- system image -t iso9660 system.scm)
    guix shell python qemu dosfstools diffutils coreutils -- python3 tests/vm.py "$iso"

VM はテスト専用の仮想 USB だけを初期化します。ホストの鍵や実ディスクは使いません。
実機での起動、USB の認識、キーボード配列、pinentry の端末表示は別途確認してください。

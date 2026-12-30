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

起動用以外の USB は、あらかじめディスク全体を LUKS で暗号化し、その中に ext4 ファイルシステムを作成してください。管理スクリプトに初期化機能はありません。パーティションや、すでに開いている LUKS ボリュームは選択できません。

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
guix time-machine -C channels.scm -- system image -t iso9660 system.scm
```

生成された ISO を起動用 USB に書き込みます。書き込み先を間違えるとデータを失うため、保管用とバックアップ用は外しておきます。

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
- 信頼できる媒体だけを使い、容量・シリアル番号・UUID を記録と照合してデバイスパスを再入力します。処理中は抜き差ししないでください。

> **秘密情報の入力**
> パスフレーズは pinentry または cryptsetup の専用プロンプトだけに入力します。録画やシェルのトレースは避け、LUKS と鍵のパスフレーズは媒体を失っても復旧できるよう別途保管してください。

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
| New key name | `personal-2030` | 未使用の管理名 |
| Preset | `curve25519` | 空欄でも図の構成を選択 |
| Name &lt;email&gt; | `Alice <alice@example.org>` | 公開鍵に記録するユーザー ID（UID） |
| Primary validity | `0` | 主鍵は無期限 |
| Subkey validity | `3y` | 副鍵は 3 年間有効 |

既定の `curve25519` は主鍵・署名・認証に Ed25519、暗号化に cv25519 を使います。`ed25519` も同じ指定です。`rsa4096` ではすべて RSA 4096 になります。副鍵の追加時も選べます。どちらも耐量子方式ではありません。

**完了の目印**　主鍵のフィンガープリントを全桁記録し、バックアップの検証結果 `Verified` と世代名が表示されるまで待ちます。続いて書き出しを選びます。

<a id="profiles"></a>

### 複数の主鍵から選ぶ

![同じ UID の主鍵も管理名ごとに分離し、バックアップから一件だけ復元できる](diagrams/profiles.ja.svg)

管理名は保管用 USB の中だけで使うラベルです。先頭は半角英数字、全体は半角英数字と `-`、`_` の 1〜32 文字です。主鍵ごとに `keys/管理名/gnupg` を使います。旧形式の `gnupg` は予約名 `legacy` で選べるため、移動は不要です。

既存の鍵を操作するときは、一覧から管理名を入力し、別に記録した主鍵のフィンガープリントを全桁照合して確認します。同じ名前とメールアドレス（UID）でも別の主鍵を持てます。UID だけで本人確認をしないでください。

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

リポジトリ内で `PRIMARY_FINGERPRINT` を主鍵のフィンガープリントに置き換えます。

```sh
git config user.signingkey PRIMARY_FINGERPRINT
git commit -S
git verify-commit HEAD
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

一括保存では一覧を確認し、`ALL` と入力します。全件の検証に成功して初めて `all-…` が確定します。鍵の作成・更新に伴う自動保存は選択中の主鍵と副鍵だけです。全件の最新版が必要なら一括保存を再実行します。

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
2. 保存日時（UTC）を確認し、検証したい世代のディレクトリ名を入力します。`all-…` の場合は、その中の管理名を一つ選びます。旧形式の単独バックアップも使えます。
3. 一時復元した主鍵のフィンガープリントを記録と照合します。検証に失敗した場合や、一致しない場合は中止します。

失効証明書は検証用の鍵束だけに適用します。`Round trip skipped` は有効な署名鍵と暗号化鍵がそろわず、署名・復号の試験を省略したという意味です。

<a id="restore"></a>

### 保管用 USB の紛失・故障から復旧する

1. バックアップ用 USB と、[準備済みの復元先](#start)を用意します。元の保管用 USB は不要です。
2. `bash restore-key.sh` を実行し、上と同じ手順で世代を選び、フィンガープリントを照合します。
3. 復元先を確認して未使用の管理名を入力します。既存の管理名は上書きできません。
4. 復元した鍵で過去の署名を検証し、以前の暗号文を復号します。複数の主鍵が必要な場合は管理名ごとに繰り返します。

復元しても紛失した鍵は失効しません。[副鍵の漏えい](#compromised)や[主鍵の漏えい](#primary)が疑われる場合は別途対応してください。

<a id="maintenance"></a>

## 06　鍵の更新と世代交代

<a id="renew"></a>

### 有効期限を延長する

`bash renew-key.sh` で主鍵のフィンガープリントを一つ、または副鍵のフィンガープリントを空白区切りで入力し、現在からの有効期間を指定します。主鍵の期限が切れている場合は、先に主鍵を延長します。

<a id="rotate"></a>

### 副鍵を追加・交換する

![通常は新しい副鍵を確認してから旧副鍵を失効させる。漏えい時は直ちに失効させる](diagrams/rotation.ja.svg)

1. `bash add-subkey.sh` でプリセットと用途を選びます。署名は `sign`、認証は `auth`、暗号化は `encr` です。
2. 新しい鍵を配布し、日常用 PC で使えることを確認します。
3. `bash revoke-subkey.sh` で旧副鍵を指定し、理由を選択します。対象を再確認して `REVOKE` と入力します。過去の復号用に古い秘密副鍵も残します。

<a id="compromised"></a>

### 副鍵が漏えいしたとき

> **失効は取り消せません。** 新しい副鍵の準備を待たず、`bash revoke-subkey.sh` で漏えいした副鍵のフィンガープリントを指定します。理由 `2` を選び、対象を確認して `REVOKE` と入力します。

更新後の公開鍵を再配布します。SSH 認証鍵の場合はサーバーの `authorized_keys` から該当する旧鍵も削除してください。

<a id="primary"></a>

### 主鍵を移行する

1. 新しい管理名で主鍵を作成し、新旧両方の公開鍵を書き出します。
2. 旧鍵を信頼できる場合は、新旧のフィンガープリントと移行日を記した文書に旧鍵の署名用副鍵で署名し、公開鍵とともに配布します。
3. 受け手には既知の旧鍵で署名を検証し、新しいフィンガープリントを別経路でも確認してもらいます。
4. 日常用 PC の Git と SSH の設定を更新し、過去の署名検証用に旧公開鍵を残します。復号に使う旧秘密副鍵はオフラインで保管します。

**旧主鍵の漏えいが疑われる場合**は、旧鍵の署名を根拠にせず、信頼できる別経路で本人確認をやり直してください。`revoke-subkey.sh` の対象は副鍵だけです。

<a id="passphrase"></a>

### パスフレーズを変更する

`bash change-passphrase.sh` は秘密鍵のパスフレーズを変更します。過去のバックアップ、移送済みのコピー、LUKS のパスフレーズは変わりません。

<a id="finish"></a>

## 07　終了前の確認

更新後の保存や書き出しに失敗しても、保管用 USB には変更が残ります。鍵の状態を確認し、必要に応じて `bash backup-key.sh` と `bash export-key.sh` を再実行します。

- [ ] 変更した鍵のバックアップを検証した。
- [ ] 期限や副鍵の変更を反映した公開鍵を再配布し、必要な副鍵と SSH の設定を更新した。
- [ ] `lsblk` で起動用以外の媒体がアンマウントされ、LUKS ボリュームが閉じていることを確認した。

データ用の USB を取り外し、`poweroff` を実行します。

<a id="tests"></a>

## 開発者向けの自動テスト

![元の保管用 USB を取り外して再起動し、バックアップから復元して過去の署名と暗号文を検証する](diagrams/vm.ja.svg)

VM では、最初の起動時に作った署名と暗号文を、復元後の鍵で検証・復号できるか確かめます。元の保管用 USB は 2 回目の起動には接続しません。

リポジトリのルートで実行します。`tests/run.sh` は `/dev/shm` に一時ディレクトリを作り、使い捨ての鍵で検証します。

    guix shell bash coreutils gnupg gawk sed grep diffutils shellcheck git openssh -- bash tests/run.sh
    bash tests/image.sh
    iso=$(guix time-machine -C channels.scm -- system image -t iso9660 system.scm)
    guix shell python qemu -- python3 tests/vm.py "$iso"

VM は空の仮想 USB だけを初期化します。ホストの鍵や実ディスクは使いません。
実機での起動、USB の認識、キーボード配列、pinentry の端末表示は別途確認してください。

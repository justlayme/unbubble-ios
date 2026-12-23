"""Unbubble 1.3.2's App Store listing in 17 locales, built from the live 1.3.1 texts
(argument 1: a JSON of locale -> localization attributes) and written to dev/listing-1.3.2.json.

Free and open source is the headline (owner, 2026-12-23). Apple's 2.3.7 keeps price words out
of the name, subtitle and screenshots, so "open source" goes in the subtitle and "free" leads
the description, the promotional text and the keywords. The name stays (owner, 2026-12-01).
Gone: "every other way starts on a Mac or a PC" (other apps work on the phone too), and the
keywords for things the app doesn't do ("group", "transfer").
"""
import json, os, re, sys

URL = "https://github.com/justlayme/unbubble"
live = json.load(open(sys.argv[1]))
notes = json.load(open(os.path.expanduser("~/ios-work-1222/release/listing-1.3.2.json")))

# sub, keywords, promo, lead (first line), head (section title), three bullets, the false
# sentence to drop, the old section's title, and two lines for What's New.
T = {
"en-US": dict(
  sub="Open Source: Save Texts to PDF",
  kw="sms,print,free,csv,backup,imessages,notes,without,computer,mac,pc,iphone,court,evidence,transcript",
  promo="Free and open source. Save a whole conversation from Messages as a PDF or CSV, right on your iPhone. No subscription, no account, no ads, nothing to unlock.",
  lead="Free and open source: save your iPhone text messages as a PDF or CSV, with no subscription, no account and no ads.",
  head="FREE AND OPEN SOURCE",
  b=["Nothing to unlock. PDF, CSV, photos, files and notes are all included",
     "No subscription, no account, no ads and no server",
     "The code and the Shortcuts it uses are public, so anyone can check what happens to your messages: "],
  drop="Every other way to export iPhone messages starts on a Mac or a PC. ", old="OPEN SOURCE",
  new=["Saving photos and files from a long chat writes far less to your iPhone's storage.",
       "Unbubble is open source, and its code is now one tap from the home screen."]),
"de-DE": dict(
  sub="Open Source: SMS als PDF & CSV",
  kw="nachrichten,kostenlos,drucken,speichern,sichern,backup,chat,notizen,verlauf,imessage,beweis,gericht",
  promo="Kostenlos und Open Source. Sichere einen ganzen Chat aus Nachrichten als PDF oder CSV, direkt auf dem iPhone. Ohne Abo, ohne Konto, ohne Werbung.",
  lead="Kostenlos und Open Source: Sichere deine iPhone-Nachrichten als PDF oder CSV, ohne Abo, ohne Konto und ohne Werbung.",
  head="KOSTENLOS UND OPEN SOURCE",
  b=["Nichts freizuschalten. PDF, CSV, Fotos, Dateien und Notizen sind alle enthalten",
     "Kein Abo, kein Konto, keine Werbung und kein Server",
     "Der Code und die verwendeten Kurzbefehle sind öffentlich. So kann jeder prüfen, was mit deinen Nachrichten passiert: "],
  drop="Jeder andere Weg, iPhone-Nachrichten zu exportieren, beginnt an einem Mac oder PC. ", old="OPEN SOURCE",
  new=["Beim Sichern von Fotos und Dateien aus langen Chats wird deutlich weniger auf den iPhone-Speicher geschrieben.",
       "Unbubble ist Open Source, und der Code ist jetzt nur einen Tipp vom Startbildschirm entfernt."]),
"fr-FR": dict(
  sub="Open source : messages en PDF",
  kw="textos,gratuit,csv,imprimer,sauvegarder,enregistrer,conversation,imessage,notes,preuve,tribunal,sans",
  promo="Gratuite et open source. Enregistrez toute une conversation de Messages en PDF ou CSV, sur votre iPhone. Sans abonnement, sans compte, sans publicité.",
  lead="Gratuite et open source : enregistrez les messages de votre iPhone en PDF ou CSV, sans abonnement, sans compte et sans publicité.",
  head="GRATUITE ET OPEN SOURCE",
  b=["Rien à débloquer. PDF, CSV, photos, fichiers et notes sont tous inclus",
     "Ni abonnement, ni compte, ni publicité, ni serveur",
     "Le code et les raccourcis utilisés sont publics : chacun peut vérifier ce que deviennent vos messages. "],
  drop="Toutes les autres façons d’exporter les messages d’un iPhone commencent sur un Mac ou un PC. ", old="OPEN SOURCE",
  new=["Enregistrer les photos et fichiers d'une longue conversation écrit beaucoup moins sur le stockage de l'iPhone.",
       "Unbubble est open source, et son code est désormais accessible depuis l'écran d'accueil de l'app."]),
"es-MX": dict(
  sub="Código abierto: SMS a PDF, CSV",
  kw="gratis,guardar,imprimir,respaldo,textos,conversacion,imessage,notas,pruebas,juicio,sin,computadora",
  promo="Gratis y de código abierto. Guarda una conversación completa de Mensajes en PDF o CSV, en tu iPhone. Sin suscripción, sin cuenta, sin anuncios.",
  lead="Gratis y de código abierto: guarda los mensajes de tu iPhone en PDF o CSV, sin suscripción, sin cuenta y sin anuncios.",
  head="GRATIS Y DE CÓDIGO ABIERTO",
  b=["Nada que desbloquear. PDF, CSV, fotos, archivos y notas, todo incluido",
     "Sin suscripción, sin cuenta, sin anuncios y sin servidor",
     "El código y los atajos que usa son públicos, para que cualquiera pueda comprobar qué pasa con tus mensajes: "],
  drop="Cualquier otra forma de exportar los mensajes del iPhone empieza en una Mac o una PC. ", old="CÓDIGO ABIERTO",
  new=["Guardar las fotos y los archivos de un chat largo escribe mucho menos en el almacenamiento del iPhone.",
       "Unbubble es de código abierto, y ahora su código está a un toque de la pantalla de inicio."]),
"pt-BR": dict(
  sub="Código aberto: SMS em PDF, CSV",
  kw="gratis,salvar,imprimir,backup,conversa,textos,imessage,notas,prova,processo,sem,computador,arquivo",
  promo="Grátis e de código aberto. Salve uma conversa inteira do Mensagens em PDF ou CSV, no próprio iPhone. Sem assinatura, sem conta, sem anúncios.",
  lead="Grátis e de código aberto: salve as mensagens do seu iPhone em PDF ou CSV, sem assinatura, sem conta e sem anúncios.",
  head="GRÁTIS E DE CÓDIGO ABERTO",
  b=["Nada para desbloquear. PDF, CSV, fotos, arquivos e notas, tudo incluído",
     "Sem assinatura, sem conta, sem anúncios e sem servidor",
     "O código e os atalhos usados são públicos, então qualquer pessoa pode conferir o que acontece com suas mensagens: "],
  drop="Qualquer outra forma de exportar as mensagens do iPhone começa em um Mac ou PC. ", old="CÓDIGO ABERTO",
  new=["Salvar as fotos e os arquivos de uma conversa longa grava muito menos no armazenamento do iPhone.",
       "O Unbubble é de código aberto, e agora o código está a um toque da tela inicial."]),
"ru": dict(
  sub="Открытый код: SMS в PDF и CSV",
  kw="бесплатно,documents,printer,conversations,police,report,dispute,family,law,judge,hearing,claim",
  promo="Бесплатно, с открытым кодом. Сохраните всю переписку из «Сообщений» в PDF или CSV прямо на iPhone. Без подписки, учётной записи и рекламы.",
  lead="Бесплатно и с открытым кодом: сохраните сообщения с iPhone в PDF или CSV без подписки, учётной записи и рекламы.",
  head="БЕСПЛАТНО И С ОТКРЫТЫМ КОДОМ",
  b=["Ничего не нужно разблокировать: PDF, CSV, фото, файлы и заметки уже включены",
     "Без подписки, без учётной записи, без рекламы и без сервера",
     "Код и используемые быстрые команды открыты, и каждый может проверить, что происходит с вашими сообщениями: "],
  drop="Любой другой способ экспортировать сообщения iPhone начинается на Mac или ПК. ", old="ОТКРЫТЫЙ КОД",
  new=["При сохранении фото и файлов из длинной переписки на накопитель iPhone записывается гораздо меньше данных.",
       "У Unbubble открытый код, и теперь он доступен в одно касание с главного экрана приложения."]),
"vi": dict(
  sub="Mã nguồn mở: SMS sang PDF, CSV",
  kw="convert,download,texts,history,thread,log,imessage,copy,share,keep,printout,email,offline,harassment",
  promo="Miễn phí và mã nguồn mở. Lưu cả cuộc trò chuyện trong Tin nhắn thành PDF hoặc CSV ngay trên iPhone. Không thuê bao, không tài khoản, không quảng cáo.",
  lead="Miễn phí và mã nguồn mở: lưu tin nhắn iPhone thành PDF hoặc CSV, không thuê bao, không tài khoản và không quảng cáo.",
  head="MIỄN PHÍ VÀ MÃ NGUỒN MỞ",
  b=["Không phải mở khóa gì. PDF, CSV, ảnh, tệp và ghi chú đều có sẵn",
     "Không thuê bao, không tài khoản, không quảng cáo và không máy chủ",
     "Mã nguồn và các Phím tắt được dùng đều công khai, nên ai cũng có thể kiểm tra điều gì xảy ra với tin nhắn của bạn: "],
  drop="Mọi cách khác để xuất tin nhắn iPhone đều bắt đầu trên Mac hoặc PC. ", old="MÃ NGUỒN MỞ",
  new=["Lưu ảnh và tệp từ cuộc trò chuyện dài ghi ít dữ liệu hơn nhiều vào bộ nhớ iPhone.",
       "Unbubble là mã nguồn mở, và giờ bạn có thể mở mã nguồn chỉ với một chạm từ màn hình chính của ứng dụng."]),
"ar-SA": dict(
  sub="مفتوح المصدر: SMS إلى PDF وCSV",
  kw="مجاني,حفظ,طباعة,ملاحظات,imessage,markdown,logs,timestamps,dates,sheet,threads,attorney,records",
  promo="مجاني ومفتوح المصدر. احفظ محادثة كاملة من تطبيق الرسائل بصيغة PDF أو CSV على iPhone مباشرةً. بلا اشتراك ولا حساب ولا إعلانات.",
  lead="مجاني ومفتوح المصدر: احفظ رسائل iPhone بصيغة PDF أو CSV، بلا اشتراك ولا حساب ولا إعلانات.",
  head="مجاني ومفتوح المصدر",
  b=["لا شيء يحتاج إلى فتح. PDF وCSV والصور والملفات والملاحظات كلها متاحة",
     "بلا اشتراك ولا حساب ولا إعلانات ولا خادم",
     "الشيفرة والاختصارات المستخدمة منشورة للعامة، ليتمكن أي شخص من التحقق مما يحدث لرسائلك: "],
  drop="كل طريقة أخرى لتصدير رسائل iPhone تبدأ على Mac أو كمبيوتر شخصي. أما Unbubble فيبدأ وينتهي على iPhone.", old="مفتوح المصدر",
  put="يبدأ Unbubble وينتهي على iPhone.",
  new=["حفظ الصور والملفات من محادثة طويلة يكتب بيانات أقل بكثير على مساحة تخزين iPhone.",
       "Unbubble مفتوح المصدر، وأصبحت شيفرته على بُعد لمسة من الشاشة الرئيسية للتطبيق."]),
"ja": dict(
  sub="オープンソース:SMSをPDF・CSVに",
  kw="無料,エクスポート,保存,印刷,バックアップ,メモ,履歴,会話,記録,証拠,裁判,弁護士,パソコン不要,iphone,imessage,ショートメール,トーク",
  promo="無料のオープンソースアプリ。メッセージのトークを丸ごと、iPhoneだけでPDFまたはCSVに保存できます。サブスクリプション、アカウント、広告はありません。",
  lead="無料でオープンソース。iPhoneのメッセージをPDFまたはCSVで保存できます。サブスクリプションも、アカウントも、広告もありません。",
  head="無料・オープンソース",
  b=["追加購入は不要。PDF、CSV、写真、ファイル、メモの書き出しがすべて使えます",
     "サブスクリプション、アカウント、広告、サーバーはすべてなし",
     "コードと使用するショートカットは公開されており、メッセージがどう扱われるかを誰でも確認できます:"],
  drop="iPhoneのメッセージを書き出す他の方法は、すべてMacやPCから始まります。", old="オープンソース",
  new=["長いトークの写真やファイルを保存するとき、iPhoneのストレージへの書き込みが大幅に減りました。",
       "Unbubbleはオープンソースです。アプリのホーム画面からワンタップでコードを開けるようになりました。"]),
"ko": dict(
  sub="오픈 소스: SMS를 PDF·CSV로",
  kw="무료,저장,인쇄,백업,대화,기록,증거,소송,변호사,컴퓨터없이,아이폰,메모,imessage,download,archive,proof,private",
  promo="무료 오픈 소스 앱. 메시지 앱의 대화 전체를 iPhone에서 바로 PDF나 CSV로 저장하세요. 구독도, 계정도, 광고도 없습니다.",
  lead="무료 오픈 소스 앱입니다. 구독도, 계정도, 광고도 없이 iPhone 문자 메시지를 PDF나 CSV로 저장하세요.",
  head="무료, 그리고 오픈 소스",
  b=["잠긴 기능이 없습니다. PDF, CSV, 사진, 파일, 메모 내보내기가 모두 포함됩니다",
     "구독, 계정, 광고, 서버 모두 없음",
     "코드와 앱이 사용하는 단축어가 공개되어 있어, 메시지가 어떻게 처리되는지 누구나 확인할 수 있습니다: "],
  drop="iPhone 메시지를 내보내는 다른 모든 방법은 Mac이나 PC에서 시작합니다. ", old="오픈 소스",
  new=["긴 대화의 사진과 파일을 저장할 때 iPhone 저장 공간에 쓰는 데이터가 크게 줄었습니다.",
       "Unbubble은 오픈 소스이며, 이제 앱 홈 화면에서 탭 한 번으로 코드를 볼 수 있습니다."]),
"zh-Hans": dict(
  sub="开源:消息和短信转 PDF、CSV",
  kw="免费,信息,备份,保存,打印,聊天记录,备忘录,证据,律师,imessage,record,legal,lawyer,divorce,custody,proof,history",
  promo="免费且开源。直接在 iPhone 上把“信息”中的整个对话保存为 PDF 或 CSV。无订阅、无账户、无广告,没有需要解锁的功能。",
  lead="免费且开源:把 iPhone 短信保存为 PDF 或 CSV,无订阅、无账户、无广告。",
  head="免费且开源",
  b=["没有需要解锁的功能。PDF、CSV、照片、文件和备忘录导出全部包含",
     "无订阅、无账户、无广告、无服务器",
     "代码及其使用的快捷指令均已公开,任何人都可以查看你的信息是如何处理的:"],
  drop="其他所有导出 iPhone 信息的方法都要从 Mac 或 PC 开始。", old="开源",
  new=["保存长对话中的照片和文件时,写入 iPhone 储存空间的数据大幅减少。",
       "Unbubble 是开源 App,现在可从 App 主屏幕一键查看代码。"]),
"zh-Hant": dict(
  sub="開源:訊息與簡訊轉 PDF、CSV",
  kw="免費,備份,儲存,列印,聊天紀錄,備忘錄,證據,律師,imessage,photos,attachments,spreadsheet,archive,document,extract",
  promo="免費且開放原始碼。直接在 iPhone 上把「訊息」中的整段對話存成 PDF 或 CSV。沒有訂閱、沒有帳號、沒有廣告,也沒有需要解鎖的功能。",
  lead="免費且開放原始碼:把 iPhone 簡訊存成 PDF 或 CSV,沒有訂閱、沒有帳號、沒有廣告。",
  head="免費且開放原始碼",
  b=["沒有需要解鎖的功能。PDF、CSV、照片、檔案和備忘錄匯出全部包含",
     "沒有訂閱、沒有帳號、沒有廣告、沒有伺服器",
     "程式碼及其使用的捷徑皆已公開,任何人都能查看你的訊息是如何處理的:"],
  drop="其他所有匯出 iPhone 訊息的方法,都得從 Mac 或 PC 開始。", old="開放原始碼",
  new=["儲存長對話中的照片和檔案時,寫入 iPhone 儲存空間的資料大幅減少。",
       "Unbubble 是開放原始碼 App,現在可從 App 主畫面一鍵查看程式碼。"]),
}
T["es-ES"] = {**T["es-MX"], "kw": "gratis,guardar,imprimir,copia,seguridad,textos,conversacion,imessage,notas,pruebas,sin,ordenador"}
T["fr-CA"] = T["fr-FR"]
for l in ("en-GB", "en-AU", "en-CA"): T[l] = T["en-US"]

EN_FIRST = ("Unbubble exports your text messages and your notes straight off your iPhone. No Mac, no PC, no cable and no backup. "
            "Pick a conversation in Messages and save its whole history, or export every note in Notes as Markdown, PDF or CSV.")

def without(text, start):
    lines = text.split("\n")
    kept = [l for l in lines if not l.startswith(start)]
    assert len(kept) == len(lines) - 1, start
    return "\n".join(kept)

def describe(loc):
    t, blocks = T[loc], live[loc]["description"].strip().split("\n\n")
    if loc.startswith("en"): blocks[0] = EN_FIRST
    # The old section and the closing line both move to the top.
    old = [b for b in blocks if b.split("\n")[0].strip() == t["old"]]
    assert len(old) == 1 and URL in old[0], (loc, len(old))
    closing = blocks[-1]
    assert "\n" not in closing and closing.startswith(("Unbubble", "O Unbubble")), (loc, closing)
    blocks = [b for b in blocks[:-1] if b is not old[0]]
    section = "\n".join([t["head"]] + [f"• {b}" for b in t["b"]]) + URL
    text = "\n\n".join([t["lead"], blocks[0], section] + blocks[1:])
    assert text.count(t["drop"]) == 1, (loc, "the false sentence")
    text = text.replace(t["drop"], t.get("put", ""))
    if loc.startswith("en"):
        text = text.replace("Can I export my Apple Notes? Yes. Choose Notes and export every note as Markdown, PDF or CSV, with its folder and dates.",
                            "Can I export my Apple Notes? Yes, every note, as Markdown, PDF or CSV.")
        # Said above, under "Every message, every detail".
        text = without(text, "Does it export SMS too?")
    if loc == "pt-BR":
        text = without(without(text, "Também exporta SMS?"), "Posso imprimir mensagens")
    return text

# Corrections from the 2026-12-23 review, locale by locale: promises the app doesn't make ("every
# photo"), Spain's Spanish, labels as the app shows them, and unidiomatic phrases.
FIXES = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "listing-fixes-1.3.2.json")))
FULL = {"zh-Hans": str.maketrans(",:?;", "，：？；"), "zh-Hant": str.maketrans(",:?;", "，：？；"), "ja": str.maketrans(":?()", "：？（）")}

def correct(loc, row):
    for a, b in FIXES[loc]:
        hits = [k for k in row if a in row[k]]
        assert hits and all(row[k].count(a) == 1 for k in hits), (loc, a, hits)
        for k in hits: row[k] = row[k].replace(a, b)
    if loc in FULL:
        for k in ("subtitle", "promotionalText", "description", "whatsNew"):
            row[k] = "".join(p if p.startswith("https://") else p.translate(FULL[loc]) for p in re.split(r"(https?://\S+)", row[k]))
    return row

out, bad = {}, []
for loc, now in live.items():
    t = T[loc]; name = now["name"]
    row = {"subtitle": t["sub"], "keywords": t["kw"], "promotionalText": t["promo"], "description": describe(loc),
           "whatsNew": "\n".join(["• " + t["new"][0], notes[loc]["whatsNew"], "• " + t["new"][1]])}
    row = correct(loc, row)
    out[loc] = row
    for field, most in (("subtitle", 30), ("keywords", 100), ("promotionalText", 170), ("description", 4000), ("whatsNew", 4000)):
        if len(row[field]) > most: bad.append((loc, field, len(row[field])))
    words = t["kw"].split(",")
    seen = {w for w in re.split(r"[\W_]+", (name + " " + t["sub"]).lower()) if w}
    if len(set(words)) != len(words) or ", " in t["kw"]: bad.append((loc, "keywords repeat or have a space"))
    if set(words) & seen: bad.append((loc, "in name or subtitle", set(words) & seen))
    if "imessage" in (name + t["sub"]).lower(): bad.append((loc, "iMessage in the name or subtitle"))
    if row["description"].count(URL) != 1: bad.append((loc, "link"))
    print(f"{loc:8} sub {len(t['sub']):>2} kw {len(t['kw']):>3} promo {len(t['promo']):>3} desc {len(row['description'])}")
if bad: raise SystemExit("\n".join(map(str, bad)))
json.dump(out, open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "listing-1.3.2.json"), "w"), ensure_ascii=False, indent=1)

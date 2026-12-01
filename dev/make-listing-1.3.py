#!/usr/bin/env python3
"""Builds listing-1.3.json, the App Store text for Unbubble 1.3 (Notes export), from the
1.2.7 listing as it was live on 2026-12-01 (listing-1.2.7.json, read from App Store Connect).

What changes, per the owner's decisions recorded 2026-11-30 for the release that ships Notes:
- English name "Unbubble: Export Texts & Notes" (30), with messages moved to the subtitle.
- "The first and only app" is gone from every locale (an unbacked claim).
- A Notes section in every description, after the CSV section; a localized What's New.
- Keywords: the local word for notes (or an English Notes term where a locale's keywords are
  English), in place of a word the name or subtitle already covers.
Other locales keep their names and subtitles (the 2026-11-12 search setup).

Usage: make-listing-1.3.py listing-1.2.7.json listing-1.3.json
"""
import json
import sys

EN_NOTES = """EXPORT YOUR APPLE NOTES
• Every note in Notes, in every folder you allow, newest first
• Markdown: a .zip with one file per note, in its folders, with its title and the dates it was made and last changed. Ready for Obsidian, Bear, Notion or any text editor
• PDF: a printable book of your notes, with a cover page and a SHA-256 fingerprint of its contents
• CSV: one row per note, with its title, folder, dates and text
• Export only some folders, or stop at any time and use the notes that have arrived
• Choose Notes at the top of Unbubble and add the Notes Shortcut once. Your notes never leave your iPhone
• Photos, drawings and files inside notes stay in Notes, and locked notes stay locked"""

EN = {
    "p1": "Unbubble exports your text messages and your notes straight off your iPhone. No Mac, no PC, no computer, no cable and no backup. Pick a conversation in Messages and save its whole history as a PDF or a CSV, or export every note in Notes as Markdown, PDF or CSV, right on your phone.",
    "notes": EN_NOTES,
    "promo": "Export your messages and your Apple Notes straight off your iPhone. No Mac, no PC, no backup. PDF, CSV or Markdown, and nothing leaves your phone.",
    "whatsNew": "• New: export your Apple Notes. Choose Notes at the top of Unbubble, add the Notes Shortcut once, and save every note as Markdown files in their folders, a printable PDF or a CSV spreadsheet, with the dates each was made and last changed. Like your messages, your notes never leave your iPhone.\n• Stop a notes export at any time and use the notes that have arrived.",
}

T = {
    "es": {
        "p1": "Unbubble exporta tus mensajes de texto y tus notas directo desde tu iPhone. Sin Mac, sin PC, sin {pc}, sin cable y sin respaldo. Elige una conversación en Mensajes y guarda todo su historial en PDF o CSV, o exporta todas tus notas de Notas en Markdown, PDF o CSV, en tu teléfono.",
        "notes": """EXPORTA TUS NOTAS DE APPLE
• Todas las notas de la app Notas, en cada carpeta que permitas, de la más reciente a la más antigua
• Markdown: un .zip con un archivo por nota, en sus carpetas, con su título y las fechas en que se creó y se modificó. Listo para Obsidian, Bear, Notion o cualquier editor de texto
• PDF: un libro imprimible de tus notas, con portada y una huella SHA-256 de su contenido
• CSV: una fila por nota, con título, carpeta, fechas y texto
• Exporta solo algunas carpetas, o detente cuando quieras y usa las notas que ya llegaron
• Elige Notas arriba en Unbubble y añade el atajo de Notas una sola vez. Tus notas nunca salen de tu iPhone
• Las fotos, dibujos y archivos dentro de las notas se quedan en Notas, y las notas bloqueadas siguen bloqueadas""",
        "promo": "Exporta tus mensajes y tus notas de Apple directo desde tu iPhone. Sin Mac, sin PC, sin respaldo. En PDF, CSV o Markdown, y nada sale de tu teléfono.",
        "whatsNew": "• Nuevo: exporta tus notas de Apple. Elige Notas arriba en Unbubble, añade el atajo de Notas una sola vez y guarda todas tus notas como archivos Markdown en sus carpetas, un PDF imprimible o una hoja de cálculo CSV, con las fechas en que se creó y se modificó cada una. Igual que tus mensajes, tus notas nunca salen de tu iPhone.\n• Detén una exportación de notas cuando quieras y usa las notas que ya llegaron.",
    },
    "fr": {
        "p1": "Unbubble exporte vos SMS, vos iMessages et vos notes directement depuis votre iPhone. Sans Mac, sans PC, sans ordinateur, sans câble et sans sauvegarde. Choisissez une conversation dans Messages et enregistrez tout son historique en PDF ou en CSV, ou exportez toutes vos notes en Markdown, PDF ou CSV, sur votre téléphone.",
        "notes": """EXPORTER VOS NOTES APPLE
• Toutes les notes de l'app Notes, dans chaque dossier autorisé, de la plus récente à la plus ancienne
• Markdown : un .zip avec un fichier par note, dans ses dossiers, avec son titre et ses dates de création et de modification. Prêt pour Obsidian, Bear, Notion ou tout éditeur de texte
• PDF : un livre imprimable de vos notes, avec une page de garde et une empreinte SHA-256 du contenu
• CSV : une ligne par note, avec titre, dossier, dates et texte
• Exportez seulement certains dossiers, ou arrêtez à tout moment et gardez les notes déjà arrivées
• Choisissez Notes en haut d'Unbubble et ajoutez le raccourci Notes une seule fois. Vos notes ne quittent jamais votre iPhone
• Les photos, dessins et fichiers dans les notes restent dans Notes, et les notes verrouillées restent verrouillées""",
        "promo": "Exportez vos messages et vos notes Apple directement depuis votre iPhone. Sans Mac, sans PC, sans sauvegarde. En PDF, CSV ou Markdown, sans rien envoyer.",
        "whatsNew": "• Nouveau : exportez vos notes Apple. Choisissez Notes en haut d'Unbubble, ajoutez le raccourci Notes une seule fois, et enregistrez toutes vos notes en fichiers Markdown dans leurs dossiers, en PDF imprimable ou en tableur CSV, avec les dates de création et de modification de chacune. Comme vos messages, vos notes ne quittent jamais votre iPhone.\n• Arrêtez un export de notes à tout moment et gardez les notes déjà arrivées.",
    },
    "de": {
        "p1": "Unbubble exportiert deine SMS, iMessages und Notizen direkt von deinem iPhone. Ohne Mac, ohne PC, ohne Computer, ohne Kabel und ohne Backup. Wähle einen Chat in Nachrichten und speichere den gesamten Verlauf als PDF oder CSV, oder exportiere alle Notizen als Markdown, PDF oder CSV, direkt auf dem Telefon.",
        "notes": """APPLE NOTIZEN EXPORTIEREN
• Alle Notizen aus der Notizen-App, in jedem Ordner, den du erlaubst, die neuesten zuerst
• Markdown: eine .zip mit einer Datei pro Notiz, in ihren Ordnern, mit Titel und dem Datum der Erstellung und letzten Änderung. Bereit für Obsidian, Bear, Notion oder jeden Texteditor
• PDF: ein druckbares Buch deiner Notizen, mit Deckblatt und einem SHA-256-Fingerabdruck des Inhalts
• CSV: eine Zeile pro Notiz, mit Titel, Ordner, Datum und Text
• Exportiere nur einige Ordner, oder hör jederzeit auf und nutze die Notizen, die schon angekommen sind
• Wähle oben in Unbubble Notizen und füge den Notizen-Kurzbefehl einmal hinzu. Deine Notizen verlassen nie dein iPhone
• Fotos, Zeichnungen und Dateien in Notizen bleiben in Notizen, und gesperrte Notizen bleiben gesperrt""",
        "promo": "Exportiere deine Nachrichten und Apple Notizen direkt vom iPhone. Ohne Mac, ohne PC, ohne Backup. Als PDF, CSV oder Markdown, und nichts verlässt dein Telefon.",
        "whatsNew": "• Neu: Exportiere deine Apple Notizen. Wähle oben in Unbubble Notizen, füge den Notizen-Kurzbefehl einmal hinzu und speichere alle Notizen als Markdown-Dateien in ihren Ordnern, als druckbares PDF oder als CSV-Tabelle, mit dem Datum der Erstellung und letzten Änderung. Wie deine Nachrichten verlassen auch deine Notizen nie dein iPhone.\n• Beende einen Notizen-Export jederzeit und nutze die Notizen, die schon angekommen sind.",
    },
    "pt": {
        "p1": "Unbubble exporta suas mensagens de texto e suas notas direto do iPhone. Sem Mac, sem PC, sem computador, sem cabo e sem backup. Escolha uma conversa no Mensagens e salve todo o histórico em PDF ou CSV, ou exporte todas as notas do Notas em Markdown, PDF ou CSV, no próprio celular.",
        "notes": """EXPORTE SUAS NOTAS DA APPLE
• Todas as notas do app Notas, em cada pasta que você permitir, das mais recentes às mais antigas
• Markdown: um .zip com um arquivo por nota, nas suas pastas, com título e as datas de criação e da última alteração. Pronto para Obsidian, Bear, Notion ou qualquer editor de texto
• PDF: um livro imprimível das suas notas, com capa e uma impressão digital SHA-256 do conteúdo
• CSV: uma linha por nota, com título, pasta, datas e texto
• Exporte só algumas pastas, ou pare quando quiser e use as notas que já chegaram
• Escolha Notas no topo do Unbubble e adicione o atalho de Notas uma vez. Suas notas nunca saem do iPhone
• Fotos, desenhos e arquivos dentro das notas ficam no Notas, e notas bloqueadas continuam bloqueadas""",
        "promo": "Exporte suas mensagens e suas notas da Apple direto do iPhone. Sem Mac, sem PC, sem backup. Em PDF, CSV ou Markdown, e nada sai do seu celular.",
        "whatsNew": "• Novo: exporte suas notas da Apple. Escolha Notas no topo do Unbubble, adicione o atalho de Notas uma vez e salve todas as notas como arquivos Markdown nas suas pastas, um PDF para imprimir ou uma planilha CSV, com as datas de criação e da última alteração de cada uma. Assim como suas mensagens, suas notas nunca saem do iPhone.\n• Pare uma exportação de notas quando quiser e use as notas que já chegaram.",
    },
    "ja": {
        "p1": "Unbubbleは、メッセージとメモをiPhoneから直接書き出せるアプリです。Macも、PCも、パソコンも、ケーブルも、バックアップも必要ありません。メッセージでトークを選んで全履歴をPDFまたはCSVで保存したり、メモのすべてのメモをMarkdown、PDF、CSVで書き出したりできます。すべてiPhone上で完結します。",
        "notes": """Appleのメモを書き出す
• メモAppのすべてのメモを、許可したすべてのフォルダから、新しい順に
• Markdown:メモごとに1つのファイルをフォルダ別にまとめた.zip。タイトル、作成日、最終更新日付き。Obsidian、Bear、Notionやテキストエディタでそのまま使えます
• PDF:表紙と内容のSHA-256フィンガープリント付きの、印刷できるメモ集
• CSV:1行に1つのメモ。タイトル、フォルダ、日付、本文
• 一部のフォルダだけを書き出すことも、途中で止めて届いたメモだけを使うこともできます
• Unbubbleの上部で「Notes」を選び、メモ用のショートカットを一度追加するだけ。メモがiPhoneの外に出ることはありません
• メモ内の写真、手書き、ファイルはメモAppに残り、ロックされたメモはロックされたままです""",
        "promo": "メッセージとAppleのメモを、iPhoneから直接書き出せます。Mac、PC、バックアップは不要。PDF、CSV、Markdownで保存でき、データはiPhoneの外に出ません。",
        "whatsNew": "• 新機能:Appleのメモを書き出せるようになりました。Unbubbleの上部で「Notes」を選び、メモ用のショートカットを一度追加すると、すべてのメモをフォルダ別のMarkdownファイル、印刷できるPDF、またはCSVで、作成日と最終更新日付きで保存できます。メッセージと同じく、メモもiPhoneの外には出ません。\n• メモの書き出しはいつでも止めて、届いたメモだけを使えます。",
    },
    "ko": {
        "p1": "Unbubble은 iPhone에서 바로 문자 메시지와 메모를 내보내는 앱입니다. Mac도, PC도, 컴퓨터도, 케이블도, 백업도 필요 없습니다. 메시지 앱에서 대화를 골라 전체 기록을 PDF나 CSV로 저장하거나, 메모 앱의 모든 메모를 Markdown, PDF, CSV로 iPhone에서 바로 내보낼 수 있습니다.",
        "notes": """Apple 메모 내보내기
• 메모 앱의 모든 메모를, 허용한 모든 폴더에서, 최신순으로
• Markdown: 메모마다 파일 하나씩 폴더별로 담은 .zip. 제목, 만든 날짜, 마지막 수정 날짜 포함. Obsidian, Bear, Notion이나 어떤 텍스트 편집기에서도 바로 사용
• PDF: 표지와 내용의 SHA-256 지문이 들어간, 인쇄할 수 있는 메모 모음
• CSV: 메모 하나에 한 줄, 제목, 폴더, 날짜, 본문
• 일부 폴더만 내보내거나, 언제든 멈추고 이미 도착한 메모만 사용할 수 있습니다
• Unbubble 위쪽에서 Notes를 고르고 메모 단축어를 한 번만 추가하세요. 메모는 iPhone 밖으로 나가지 않습니다
• 메모 안의 사진, 그림, 파일은 메모 앱에 남고, 잠긴 메모는 잠긴 채로 둡니다""",
        "promo": "메시지와 Apple 메모를 iPhone에서 바로 내보내세요. Mac도, PC도, 백업도 필요 없습니다. PDF, CSV, Markdown으로 저장하고, 아무것도 휴대폰 밖으로 나가지 않습니다.",
        "whatsNew": "• 새 기능: Apple 메모를 내보낼 수 있습니다. Unbubble 위쪽에서 Notes를 고르고 메모 단축어를 한 번 추가하면, 모든 메모를 폴더별 Markdown 파일, 인쇄용 PDF, CSV 스프레드시트로 만든 날짜와 마지막 수정 날짜와 함께 저장할 수 있습니다. 메시지처럼 메모도 iPhone 밖으로 나가지 않습니다.\n• 메모 내보내기는 언제든 멈추고 이미 도착한 메모만 사용할 수 있습니다.",
    },
    "zhs": {
        "p1": "Unbubble 能直接在 iPhone 上导出你的短信、iMessage 和备忘录。无需 Mac、无需 PC、无需电脑、无需数据线,也无需备份。在“信息”中选择一个对话,把完整聊天记录保存为 PDF 或 CSV;或把“备忘录”里的所有备忘录导出为 Markdown、PDF 或 CSV,全部在手机上完成。",
        "notes": """导出 Apple 备忘录
• “备忘录”中的每一条备忘录,来自你允许的每个文件夹,从新到旧
• Markdown:一个 .zip,每条备忘录一个文件,按文件夹存放,带标题、创建日期和最后修改日期。可直接用于 Obsidian、Bear、Notion 或任何文本编辑器
• PDF:可打印的备忘录合集,带封面和内容的 SHA-256 指纹
• CSV:每条备忘录一行,包含标题、文件夹、日期和正文
• 可以只导出部分文件夹,也可以随时停止,只用已经到达的备忘录
• 在 Unbubble 顶部选择 Notes,添加一次备忘录快捷指令即可。你的备忘录不会离开 iPhone
• 备忘录中的照片、手绘和文件仍留在“备忘录”中,已锁定的备忘录保持锁定""",
        "promo": "直接在 iPhone 上导出你的信息和 Apple 备忘录。无需 Mac、PC 或备份。保存为 PDF、CSV 或 Markdown,数据不会离开你的手机。",
        "whatsNew": "• 新功能:导出 Apple 备忘录。在 Unbubble 顶部选择 Notes,添加一次备忘录快捷指令,即可把所有备忘录按文件夹保存为 Markdown 文件、可打印的 PDF 或 CSV 表格,并附上每条的创建日期和最后修改日期。和信息一样,你的备忘录不会离开 iPhone。\n• 可以随时停止备忘录导出,只用已经到达的备忘录。",
    },
    "zht": {
        "p1": "Unbubble 能直接在 iPhone 上匯出你的簡訊、iMessage 和備忘錄。不需要 Mac、不需要 PC、不需要電腦、不需要傳輸線,也不需要備份。在「訊息」中選擇一段對話,把完整紀錄儲存為 PDF 或 CSV;或把「備忘錄」裡的所有備忘錄匯出為 Markdown、PDF 或 CSV,全部在手機上完成。",
        "notes": """匯出 Apple 備忘錄
• 「備忘錄」中的每一則備忘錄,來自你允許的每個資料夾,由新到舊
• Markdown:一個 .zip,每則備忘錄一個檔案,依資料夾存放,附標題、建立日期和最後修改日期。可直接用於 Obsidian、Bear、Notion 或任何文字編輯器
• PDF:可列印的備忘錄合集,附封面和內容的 SHA-256 指紋
• CSV:每則備忘錄一列,包含標題、資料夾、日期和內文
• 可以只匯出部分資料夾,也可以隨時停止,只用已經送達的備忘錄
• 在 Unbubble 頂端選擇 Notes,加入一次備忘錄捷徑即可。你的備忘錄不會離開 iPhone
• 備忘錄中的照片、手寫和檔案仍留在「備忘錄」中,已鎖定的備忘錄維持鎖定""",
        "promo": "直接在 iPhone 上匯出你的訊息和 Apple 備忘錄。不需要 Mac、PC 或備份。存成 PDF、CSV 或 Markdown,資料不會離開你的手機。",
        "whatsNew": "• 新功能:匯出 Apple 備忘錄。在 Unbubble 頂端選擇 Notes,加入一次備忘錄捷徑,就能把所有備忘錄依資料夾存成 Markdown 檔、可列印的 PDF 或 CSV 試算表,並附上每則的建立日期和最後修改日期。和訊息一樣,你的備忘錄不會離開 iPhone。\n• 可以隨時停止備忘錄匯出,只用已經送達的備忘錄。",
    },
    "ru": {
        "p1": "Unbubble экспортирует ваши SMS, iMessage и заметки прямо с iPhone. Без Mac, без ПК, без компьютера, без кабеля и без резервной копии. Выберите переписку в «Сообщениях» и сохраните всю её историю в PDF или CSV, или экспортируйте все заметки из «Заметок» в Markdown, PDF или CSV прямо на телефоне.",
        "notes": """ЭКСПОРТ ЗАМЕТОК APPLE
• Все заметки из приложения «Заметки», из каждой разрешённой папки, от новых к старым
• Markdown: .zip с отдельным файлом для каждой заметки, по папкам, с заголовком и датами создания и последнего изменения. Готово для Obsidian, Bear, Notion и любого текстового редактора
• PDF: сборник заметок для печати, с титульной страницей и отпечатком SHA-256 содержимого
• CSV: одна строка на заметку, с заголовком, папкой, датами и текстом
• Экспортируйте только некоторые папки или остановитесь в любой момент и используйте уже полученные заметки
• Выберите Notes вверху Unbubble и один раз добавьте быструю команду для заметок. Ваши заметки никогда не покидают iPhone
• Фото, рисунки и файлы внутри заметок остаются в «Заметках», а защищённые заметки остаются защищёнными""",
        "promo": "Экспортируйте сообщения и заметки Apple прямо с iPhone. Без Mac, без ПК, без резервной копии. В PDF, CSV или Markdown, и ничего не покидает телефон.",
        "whatsNew": "• Новое: экспорт заметок Apple. Выберите Notes вверху Unbubble, один раз добавьте быструю команду для заметок и сохраните все заметки как файлы Markdown по папкам, PDF для печати или таблицу CSV, с датами создания и последнего изменения каждой. Как и сообщения, ваши заметки никогда не покидают iPhone.\n• Остановите экспорт заметок в любой момент и используйте уже полученные заметки.",
    },
    "ar": {
        "p1": "يصدّر Unbubble رسائلك النصية وملاحظاتك مباشرةً من iPhone. بلا Mac، وبلا كمبيوتر شخصي، وبلا أي حاسوب أو كابل أو نسخة احتياطية. اختر محادثة في تطبيق الرسائل واحفظ سجلها الكامل بصيغة PDF أو CSV، أو صدّر كل ملاحظاتك من تطبيق الملاحظات بصيغة Markdown أو PDF أو CSV، على هاتفك.",
        "notes": """تصدير ملاحظات Apple
• كل ملاحظة في تطبيق الملاحظات، من كل مجلد تسمح به، من الأحدث إلى الأقدم
• Markdown: ملف ‎.zip فيه ملف لكل ملاحظة داخل مجلداتها، مع العنوان وتاريخ الإنشاء وآخر تعديل. جاهز لـ Obsidian وBear وNotion وأي محرر نصوص
• PDF: كتاب قابل للطباعة لملاحظاتك، مع صفحة غلاف وبصمة SHA-256 لمحتواه
• CSV: صف لكل ملاحظة، فيه العنوان والمجلد والتواريخ والنص
• صدّر بعض المجلدات فقط، أو توقف في أي وقت واستخدم الملاحظات التي وصلت
• اختر Notes في أعلى Unbubble وأضف اختصار الملاحظات مرة واحدة. ملاحظاتك لا تغادر iPhone أبدًا
• الصور والرسومات والملفات داخل الملاحظات تبقى في تطبيق الملاحظات، والملاحظات المقفلة تبقى مقفلة""",
        "promo": "صدّر رسائلك وملاحظات Apple مباشرةً من iPhone. بلا Mac ولا كمبيوتر ولا نسخة احتياطية. بصيغة PDF أو CSV أو Markdown، ولا يغادر شيء هاتفك.",
        "whatsNew": "• جديد: تصدير ملاحظات Apple. اختر Notes في أعلى Unbubble، وأضف اختصار الملاحظات مرة واحدة، واحفظ كل ملاحظاتك كملفات Markdown داخل مجلداتها، أو ملف PDF للطباعة، أو جدول CSV، مع تاريخ إنشاء كل ملاحظة وآخر تعديل لها. مثل رسائلك، ملاحظاتك لا تغادر iPhone أبدًا.\n• أوقف تصدير الملاحظات في أي وقت واستخدم الملاحظات التي وصلت.",
    },
    "vi": {
        "p1": "Unbubble xuất tin nhắn văn bản và ghi chú thẳng từ iPhone của bạn. Không cần Mac, không cần PC, không cần máy tính, không cần cáp và không cần bản sao lưu. Chọn một cuộc trò chuyện trong Tin nhắn và lưu toàn bộ lịch sử thành PDF hoặc CSV, hoặc xuất mọi ghi chú trong Ghi chú thành Markdown, PDF hoặc CSV, ngay trên điện thoại.",
        "notes": """XUẤT GHI CHÚ APPLE
• Mọi ghi chú trong ứng dụng Ghi chú, trong mọi thư mục bạn cho phép, mới nhất trước
• Markdown: một tệp .zip với mỗi ghi chú một tệp, theo thư mục, kèm tiêu đề, ngày tạo và ngày sửa gần nhất. Dùng ngay với Obsidian, Bear, Notion hoặc mọi trình soạn thảo văn bản
• PDF: một cuốn sổ ghi chú có thể in, có trang bìa và dấu vân tay SHA-256 của nội dung
• CSV: mỗi ghi chú một dòng, gồm tiêu đề, thư mục, ngày và nội dung
• Chỉ xuất một số thư mục, hoặc dừng bất cứ lúc nào và dùng các ghi chú đã đến
• Chọn Notes ở đầu Unbubble và thêm phím tắt Ghi chú một lần. Ghi chú của bạn không bao giờ rời khỏi iPhone
• Ảnh, hình vẽ và tệp trong ghi chú vẫn ở lại Ghi chú, và ghi chú đã khóa vẫn được khóa""",
        "promo": "Xuất tin nhắn và ghi chú Apple thẳng từ iPhone. Không cần Mac, PC hay sao lưu. Lưu thành PDF, CSV hoặc Markdown, và không gì rời khỏi điện thoại của bạn.",
        "whatsNew": "• Mới: xuất ghi chú Apple. Chọn Notes ở đầu Unbubble, thêm phím tắt Ghi chú một lần, rồi lưu mọi ghi chú thành tệp Markdown theo thư mục, PDF để in hoặc bảng tính CSV, kèm ngày tạo và ngày sửa gần nhất của từng ghi chú. Giống như tin nhắn, ghi chú của bạn không bao giờ rời khỏi iPhone.\n• Dừng việc xuất ghi chú bất cứ lúc nào và dùng các ghi chú đã đến.",
    },
}

LANG = {"es-ES": "es", "es-MX": "es", "fr-FR": "fr", "fr-CA": "fr", "de-DE": "de", "pt-BR": "pt", "ja": "ja", "ko": "ko",
        "zh-Hans": "zhs", "zh-Hant": "zht", "ru": "ru", "ar-SA": "ar", "vi": "vi"}

# (drop, add): a word the name or subtitle covers, or the weakest, makes room for notes.
KEYWORDS = {
    "en": ("message", "markdown"),   # "Messages" moves into the English subtitle
    "es-ES": ("iphone", "notas"), "es-MX": ("chat", "notas"),
    "fr-FR": ("messages", "notes"), "fr-CA": ("messages", "notes"),   # "Messages" is in their subtitle
    "de-DE": ("nachrichten", "notizen"),                            # "Nachrichten" is in its subtitle
    "pt-BR": ("chat", "notas"), "ja": ("トーク", "メモ"), "ko": ("keepsake", "메모"),
    "zh-Hans": ("thread", "备忘录"), "zh-Hant": ("share", "備忘錄"),
    "ru": ("printing", "markdown"), "ar-SA": ("reader", "obsidian"), "vi": ("message", "notes"),
}

EN_NAME = "Unbubble: Export Texts & Notes"
EN_SUBTITLE = "Messages & SMS to PDF or CSV"


def swap_keywords(keywords, drop, add):
    words = keywords.split(",")
    assert drop in words, (keywords, drop)
    words[words.index(drop)] = add
    out = ",".join(words)
    assert len(out) <= 100, (out, len(out))
    return out


def build(old):
    out = {}
    for locale, cur in old.items():
        english = locale.startswith("en-")
        t = EN if english else T[LANG[locale]]
        p1 = t["p1"].replace("{pc}", "ordenador" if locale == "es-ES" else "computadora")
        paras = cur["description"].split("\n\n")
        assert any(w in paras[0] for w in ("first and only", "primera y única", "première et la seule", "erste und einzige", "primeiro e único",
                                           "最初で唯一", "최초이자 유일한", "唯一一款", "первое и единственное", "أول وأوحد", "đầu tiên và duy nhất")), locale
        paras[0] = p1
        # After the CSV section, the fifth block (opening, without-computer, every-detail, PDF, CSV).
        csv_at = 4
        assert paras[csv_at].upper().startswith("CSV"), (locale, paras[csv_at][:30])
        # Five of the section's bullets: every note, Markdown, CSV, how to start and that
        # notes stay on the phone, and what stays in Notes. Most descriptions were already
        # near Apple's 4,000 characters.
        lines = t["notes"].split("\n")
        paras.insert(csv_at + 1, "\n".join([lines[0]] + [lines[1 + i] for i in (0, 1, 3, 5, 6)]))
        description = "\n\n".join(paras)
        if len(description) > 4000:
            # Still too long: the questions block goes, as everything it answers is said above it.
            faq = next(i for i, para in enumerate(paras) if i > csv_at + 1 and "?" in para.split("\n", 2)[1] if "\n" in para)
            del paras[faq]
            description = "\n\n".join(paras)
            print(f"{locale}: questions block left out to fit", file=sys.stderr)
        if english:
            description = description.replace(
                "It keeps only the conversation you pick.", "It keeps only the conversation you pick, or the notes you export.").replace(
                "Does it export SMS too? Yes. iMessage and SMS conversations export the same way.",
                "Does it export SMS too? Yes. iMessage and SMS conversations export the same way.\n"
                "Can I export my Apple Notes? Yes. Choose Notes and export every note as Markdown, PDF or CSV, with its folder and dates.")
        assert len(description) <= 4000, (locale, len(description))
        assert len(t["promo"]) <= 170, (locale, len(t["promo"]))
        drop, add = KEYWORDS["en" if english else locale]
        entry = {"description": description, "promotionalText": t["promo"], "whatsNew": t["whatsNew"],
                 "keywords": swap_keywords(cur["keywords"], drop, add)}
        if english:
            entry["name"], entry["subtitle"] = EN_NAME, EN_SUBTITLE
        for key, value in entry.items():
            assert "first and only" not in value.lower()
        out[locale] = entry
    assert len(EN_NAME) <= 30 and len(EN_SUBTITLE) <= 30
    return out


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    old = json.load(open(sys.argv[1]))
    new = build(old)
    json.dump(new, open(sys.argv[2], "w"), ensure_ascii=False, indent=1)
    for locale, entry in new.items():
        print(f"{locale:8} desc {len(entry['description']):4} promo {len(entry['promotionalText']):3} kw {len(entry['keywords']):3} {entry.get('name', '')}")

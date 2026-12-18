#!/usr/bin/env python3
"""What's New for 1.3.1, by locale. The rest of the listing stays as 1.3 has it."""
import json, os
EN = """• More complete chats: when iPhone files part of a conversation under another number or email, Unbubble finds it and asks before adding it.
• Sent and received are right in more chats, and each person keeps one name.
• Exports that used to stop at the same spot now carry on.
• Photos sent together all show in the PDF, and you can go back for more photos at any time.
• PDF pages show their dates, and the cover prints a fingerprint that matches your CSV.
• Start is always in sight, files show their progress, and deleting asks first.
• Notes: Unbubble shows you the iPhone setting to turn on first, and lists come out as lists in Markdown."""
ES = """• Chats más completos: cuando el iPhone guarda parte de una conversación con otro número o correo, Unbubble la encuentra y te pregunta antes de añadirla.
• Enviados y recibidos salen bien en más chats, y cada persona conserva un solo nombre.
• Las exportaciones que se detenían siempre en el mismo punto ahora continúan.
• Las fotos enviadas juntas aparecen todas en el PDF, y puedes volver a buscar más fotos cuando quieras.
• Las páginas del PDF muestran sus fechas, y la portada incluye una huella que coincide con tu CSV.
• El botón de inicio siempre está a la vista, los archivos muestran su progreso y, antes de borrar, te pregunta.
• Notas: Unbubble te indica el ajuste del iPhone que debes activar primero, y las listas salen como listas en Markdown."""
FR = """• Des conversations plus complètes : quand l'iPhone range une partie d'une conversation sous un autre numéro ou une autre adresse, Unbubble la retrouve et vous demande avant de l'ajouter.
• Envoyés et reçus sont justes dans davantage de conversations, et chaque personne garde un seul nom.
• Les exports qui s'arrêtaient toujours au même endroit continuent désormais.
• Les photos envoyées ensemble apparaissent toutes dans le PDF, et vous pouvez retourner chercher d'autres photos à tout moment.
• Les pages du PDF indiquent leurs dates, et la couverture porte une empreinte qui correspond à votre CSV.
• Le bouton de départ reste visible, les fichiers montrent leur progression et la suppression demande confirmation.
• Notes : Unbubble vous indique le réglage de l'iPhone à activer d'abord, et les listes restent des listes en Markdown."""
TEXT = {
 'en-US': EN, 'en-GB': EN, 'en-AU': EN, 'en-CA': EN, 'es-ES': ES, 'es-MX': ES, 'fr-FR': FR, 'fr-CA': FR,
 'de-DE': """• Vollständigere Chats: Wenn das iPhone einen Teil einer Unterhaltung unter einer anderen Nummer oder E-Mail ablegt, findet Unbubble ihn und fragt, bevor er dazukommt.
• Gesendet und empfangen stimmen in mehr Chats, und jede Person behält einen Namen.
• Exporte, die immer an derselben Stelle stehen blieben, laufen jetzt weiter.
• Zusammen gesendete Fotos erscheinen alle im PDF, und du kannst jederzeit weitere Fotos nachholen.
• PDF-Seiten zeigen ihr Datum, und das Deckblatt trägt einen Fingerabdruck, der zu deiner CSV passt.
• Der Startknopf ist immer sichtbar, Dateien zeigen ihren Fortschritt, und vor dem Löschen wird gefragt.
• Notizen: Unbubble nennt dir die iPhone-Einstellung, die zuerst an sein muss, und Listen bleiben in Markdown Listen.""",
 'pt-BR': """• Conversas mais completas: quando o iPhone guarda parte de uma conversa em outro número ou e-mail, o Unbubble encontra e pergunta antes de adicionar.
• Enviadas e recebidas saem certas em mais conversas, e cada pessoa mantém um só nome.
• Exportações que paravam sempre no mesmo ponto agora continuam.
• Fotos enviadas juntas aparecem todas no PDF, e você pode voltar para buscar mais fotos quando quiser.
• As páginas do PDF mostram as datas, e a capa traz uma impressão digital que confere com o seu CSV.
• O botão de início fica sempre à vista, os arquivos mostram o progresso e, antes de apagar, o app pergunta.
• Notas: o Unbubble mostra o ajuste do iPhone que precisa ser ativado primeiro, e as listas continuam listas em Markdown.""",
 'ja': """• より完全なチャット:iPhoneが会話の一部を別の番号やメールアドレスに分けている場合、Unbubbleが見つけて、追加する前に確認します。
• 送信と受信がより多くのチャットで正しくなり、1人につき1つの名前で表示されます。
• いつも同じところで止まっていた書き出しが、先へ進むようになりました。
• まとめて送られた写真がすべてPDFに表示され、写真はいつでも追加で取り込めます。
• PDFの各ページに日付が入り、表紙にはCSVと一致するフィンガープリントが印刷されます。
• 開始ボタンが常に見え、ファイル作成の進み具合が表示され、削除の前に確認します。
• メモ:最初にオンにするiPhoneの設定を案内し、リストはMarkdownでもリストのまま書き出されます。""",
 'ko': """• 더 온전한 대화: iPhone이 대화 일부를 다른 번호나 이메일로 나누어 둔 경우, Unbubble이 찾아서 추가하기 전에 물어봅니다.
• 더 많은 대화에서 보낸 메시지와 받은 메시지가 정확하게 구분되고, 한 사람은 하나의 이름으로 표시됩니다.
• 항상 같은 지점에서 멈추던 내보내기가 이제 계속 진행됩니다.
• 함께 보낸 사진이 PDF에 모두 표시되고, 언제든 사진을 더 가져올 수 있습니다.
• PDF 페이지마다 날짜가 표시되고, 표지에는 CSV와 일치하는 지문이 인쇄됩니다.
• 시작 버튼이 항상 보이고, 파일 진행 상황이 표시되며, 삭제하기 전에 확인합니다.
• 메모: 먼저 켜야 하는 iPhone 설정을 알려 주고, 목록은 Markdown에서도 목록으로 나옵니다.""",
 'zh-Hans': """• 聊天更完整:如果 iPhone 把对话的一部分归到另一个号码或邮箱下,Unbubble 会找到它,并在添加前先询问你。
• 更多聊天中的已发送和已接收显示正确,每个人只用一个名字。
• 以前总在同一处停下的导出,现在可以继续。
• 一起发送的照片会全部显示在 PDF 中,你也可以随时回去获取更多照片。
• PDF 每页都标有日期,封面印有与你的 CSV 相符的指纹。
• 开始按钮始终可见,生成文件时显示进度,删除前会先确认。
• 备忘录:Unbubble 会告诉你需要先打开的 iPhone 设置,列表在 Markdown 中仍是列表。""",
 'zh-Hant': """• 聊天更完整:如果 iPhone 把對話的一部分歸到另一個號碼或電子郵件下,Unbubble 會找到它,並在加入前先詢問你。
• 更多聊天中的已傳送和已接收顯示正確,每個人只用一個名字。
• 以前總在同一處停下的匯出,現在可以繼續。
• 一起傳送的照片會全部顯示在 PDF 中,你也可以隨時回去取得更多照片。
• PDF 每頁都標有日期,封面印有與你的 CSV 相符的指紋。
• 開始按鈕始終可見,製作檔案時顯示進度,刪除前會先確認。
• 備忘錄:Unbubble 會告訴你需要先打開的 iPhone 設定,列表在 Markdown 中仍是列表。""",
 'vi': """• Cuộc trò chuyện đầy đủ hơn: khi iPhone lưu một phần cuộc trò chuyện dưới số hoặc email khác, Unbubble tìm thấy và hỏi bạn trước khi thêm.
• Tin đã gửi và đã nhận đúng trong nhiều cuộc trò chuyện hơn, và mỗi người giữ một tên.
• Những lần xuất từng dừng ở cùng một chỗ nay tiếp tục được.
• Ảnh gửi cùng lúc đều hiện trong PDF, và bạn có thể quay lại lấy thêm ảnh bất cứ lúc nào.
• Các trang PDF hiện ngày, và trang bìa in dấu vân tay khớp với tệp CSV của bạn.
• Nút bắt đầu luôn trong tầm mắt, tệp hiện tiến độ, và ứng dụng hỏi trước khi xóa.
• Ghi chú: Unbubble chỉ cho bạn cài đặt iPhone cần bật trước, và danh sách vẫn là danh sách trong Markdown.""",
 'ru': """• Более полные чаты: если iPhone хранит часть переписки под другим номером или адресом, Unbubble находит её и спрашивает, прежде чем добавить.
• Отправленные и полученные сообщения верны в большем числе чатов, а у каждого человека одно имя.
• Экспорт, который всегда останавливался на одном месте, теперь продолжается.
• Фото, отправленные вместе, все видны в PDF, и за новыми фото можно вернуться в любой момент.
• На страницах PDF указаны даты, а на обложке напечатан отпечаток, совпадающий с вашим CSV.
• Кнопка запуска всегда на виду, для файлов показан прогресс, а перед удалением приложение спрашивает.
• Заметки: Unbubble показывает настройку iPhone, которую нужно включить сначала, а списки остаются списками в Markdown.""",
 'ar-SA': """• محادثات أكثر اكتمالًا: عندما يحفظ iPhone جزءًا من المحادثة تحت رقم أو بريد آخر، يعثر عليه Unbubble ويسألك قبل إضافته.
• المرسل والمستلم صحيحان في محادثات أكثر، ولكل شخص اسم واحد.
• عمليات التصدير التي كانت تتوقف دائمًا عند النقطة نفسها تتابع الآن.
• الصور المرسلة معًا تظهر كلها في ملف PDF، ويمكنك العودة لجلب المزيد من الصور في أي وقت.
• تعرض صفحات PDF تواريخها، ويحمل الغلاف بصمة تطابق ملف CSV.
• زر البدء ظاهر دائمًا، والملفات تعرض تقدمها، والتطبيق يسأل قبل الحذف.
• الملاحظات: يوضح لك Unbubble إعداد iPhone المطلوب تشغيله أولًا، وتبقى القوائم قوائم في Markdown.""",
}
here = os.path.dirname(os.path.abspath(__file__))
old = json.load(open(os.path.join(here, 'listing-1.3.json')))
assert set(TEXT) == set(old), set(TEXT) ^ set(old)
assert all(len(t) <= 4000 for t in TEXT.values())
FIRST = {'en': '• Your file no longer gets lost: after you close the share sheet, it stays ready to Save to Files or share again.', 'es': '• Tu archivo ya no se pierde: después de cerrar la hoja de compartir, sigue listo para Guardar en Archivos o compartirlo de nuevo.', 'fr': '• Votre fichier ne se perd plus : après avoir fermé la feuille de partage, il reste prêt à enregistrer dans Fichiers ou à partager à nouveau.', 'de': '• Deine Datei geht nicht mehr verloren: Nach dem Schließen des Teilen-Menüs bleibt sie bereit zum Sichern in Dateien oder erneuten Teilen.', 'zh-Hans': '• 文件不会再丢失:关闭共享表单后,它仍可存储到“文件”或再次共享。', 'zh-Hant': '• 檔案不再遺失:關閉分享表單後,它仍可儲存到「檔案」或再次分享。', 'pt': '• Seu arquivo não se perde mais: depois de fechar a folha de compartilhamento, ele continua pronto para Salvar em Arquivos ou compartilhar de novo.', 'ja': '• ファイルが見つからなくなることはもうありません:共有シートを閉じた後も、「ファイル」に保存したり、もう一度共有したりできます。', 'vi': '• Tệp của bạn không còn bị mất: sau khi đóng bảng chia sẻ, tệp vẫn sẵn sàng để Lưu vào Tệp hoặc chia sẻ lại.', 'ko': '• 파일을 더 이상 잃어버리지 않습니다: 공유 시트를 닫은 후에도 파일에 저장하거나 다시 공유할 수 있습니다.', 'ru': '• Файл больше не теряется: после закрытия меню «Поделиться» его можно сохранить в «Файлы» или снова поделиться им.', 'ar': '• لم يعد ملفك يضيع: بعد إغلاق ورقة المشاركة، يبقى جاهزًا للحفظ في الملفات أو للمشاركة مرة أخرى.'}
def first(locale):
    for key in (locale, locale.split('-')[0]):
        if key in FIRST: return FIRST[key]
    raise SystemExit('no file-saving line for ' + locale)
TEXT = {k: first(k) + '\n' + t for k, t in TEXT.items()}
assert all(len(t) <= 4000 for t in TEXT.values())
json.dump({k: {'whatsNew': TEXT[k]} for k in old}, open(os.path.join(here, 'listing-1.3.1.json'), 'w'), ensure_ascii=False, indent=1)
print(len(TEXT), 'locales')

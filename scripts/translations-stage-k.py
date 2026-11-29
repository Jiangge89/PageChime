#!/usr/bin/env python3
"""Machine translations of the UI into the stage K languages, merged into
PageChime/Localizable.xcstrings as "needs_review" (book-centered-design 8.3).

Run from the repository root: python3 scripts/translations-stage-k.py
Never overwrites a translation that's already there (or one a reviewer
marked "translated"); new keys from this stage also get zh-Hans and zh-Hant.
A value that is a dict is a plural variation ("one" / "other").
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "PageChime", "Localizable.xcstrings")
LANGS = ["es", "fr", "de", "ja", "ko", "pt"]

# Keys stage K adds, with English plural forms and both Chinese scripts.
NEW = {
    "%lld books": {"en": {"one": "%lld book", "other": "%lld books"}, "zh-Hans": "%lld 本书", "zh-Hant": "%lld 本書"},
    "%lld pages": {"en": {"one": "%lld page", "other": "%lld pages"}},
    "%lld pages need a look, see below. Tap a page to retake it.": {
        "en": {"one": "%lld page needs a look, see below. Tap a page to retake it.",
               "other": "%lld pages need a look, see below. Tap a page to retake it."},
        "zh-Hans": "有 %lld 页需要看一下，见下方。点一页可以重拍。",
        "zh-Hant": "有 %lld 頁需要看一下，見下方。點一頁可以重拍。",
    },
    "%lld pages ready": {"en": {"one": "%lld page ready", "other": "%lld pages ready"}, "zh-Hans": "%lld 页已就绪", "zh-Hant": "%lld 頁已就緒"},
    "%lld sounds": {"en": {"one": "%lld sound", "other": "%lld sounds"}, "zh-Hans": "共 %lld 个音效", "zh-Hant": "共 %lld 個音效"},
    "%lld sounds ready": {"en": {"one": "%lld sound ready", "other": "%lld sounds ready"}, "zh-Hans": "%lld 个音效已就绪", "zh-Hant": "%lld 個音效已就緒"},
    "%lld minutes": {"en": {"one": "%lld minute", "other": "%lld minutes"}, "zh-Hans": "%lld 分钟", "zh-Hant": "%lld 分鐘"},
    "%lld stars": {"en": {"one": "%lld star", "other": "%lld stars"}, "zh-Hans": "%lld 星", "zh-Hant": "%lld 星"},
    "sound": {"zh-Hans": "个音效", "zh-Hant": "個音效"},
    "sounds": {"zh-Hans": "个音效", "zh-Hant": "個音效"},
    "Dog bark": {"zh-Hans": "狗叫", "zh-Hant": "狗叫", "manual": True},
    "Thunder": {"zh-Hans": "雷声", "zh-Hant": "雷聲", "manual": True},
    "Rain": {"zh-Hans": "雨声", "zh-Hant": "雨聲", "manual": True},
    "%@, switched at the top of the home screen.": {"zh-Hans": "%@，在首页顶部切换。", "zh-Hant": "%@，在首頁頂部切換。"},
    "Least effective in %@: no keyword list yet, so most sounds wait for AI and come late": {
        "zh-Hans": "效果最差：%@ 还没有关键词表，大多数音效要等 AI，会晚一些",
        "zh-Hant": "效果最差：%@ 還沒有關鍵詞表，大多數音效要等 AI，會晚一些",
    },
    "If another family shared this book, about as good as every page. If not, guessed from the cover; in %@ those sounds wait for AI, so they come a little late": {
        "zh-Hans": "有人分享过：和拍整本差不多。没人分享过：按封面推测；用 %@ 读时这些音效要等 AI，会晚一点",
        "zh-Hant": "有人分享過：和拍整本差不多。沒人分享過：按封面推測；用 %@ 讀時這些音效要等 AI，會晚一點",
    },
    "%@ has no keyword list yet: most sounds wait for AI and come late, and none play offline": {
        "zh-Hans": "%@ 还没有关键词表：大多数音效要等 AI，会晚一些，没有网络时不响",
        "zh-Hant": "%@ 還沒有關鍵詞表：大多數音效要等 AI，會晚一些，沒有網路時不響",
    },
    "No keyword list for %@ yet: sounds come from AI, a little late": {
        "zh-Hans": "%@ 还没有关键词表：音效来自 AI，会晚一点",
        "zh-Hant": "%@ 還沒有關鍵詞表：音效來自 AI，會晚一點",
    },
    "No internet: in %@ sounds come from AI, so they return once you're online.": {
        "zh-Hans": "没有网络。用 %@ 读时音效来自 AI，联网后自动恢复。",
        "zh-Hant": "沒有網路。用 %@ 讀時音效來自 AI，連上網路後自動恢復。",
    },
    "The sound service isn't answering. Photographed pages still play; retrying.": {
        "zh-Hans": "音效服务暂时没有响应。拍过的页照常播放，会自动重试。",
        "zh-Hant": "音效服務暫時沒有回應。拍過的頁照常播放，會自動重試。",
    },
    "Today's live analysis on this phone is used up. Photographed books still play; it's back tomorrow.": {
        "zh-Hans": "这台手机今天的实时分析已经用完了。拍过的书照常响，明天恢复。",
        "zh-Hant": "這台手機今天的即時分析已經用完了。拍過的書照常響，明天恢復。",
    },
    "In %@, reading without photos has to wait for AI, so sounds come late. Just photograph the cover: the book goes on your shelf, and its sounds get ready before you read.": {
        "zh-Hans": "用 %@ 不拍书直接读，音效只能等 AI，会晚一些。拍一下封面就行：这本书会留在书架上，音效会提前准备好。",
        "zh-Hant": "用 %@ 不拍書直接讀，音效只能等 AI，會晚一些。拍一下封面就行：這本書會留在書架上，音效會提前準備好。",
    },
}

def p(one, other):
    return {"one": one, "other": other}

# key: (es, fr, de, ja, ko, pt)
T = {
    " (downloading)": (" (descargando)", " (téléchargement)", " (wird geladen)", "（ダウンロード中）", " (다운로드 중)", " (baixando)"),
    "%lld books": (p("%lld libro", "%lld libros"), p("%lld livre", "%lld livres"), p("%lld Buch", "%lld Bücher"), "%lld冊", "%lld권", p("%lld livro", "%lld livros")),
    "%lld pages": (p("%lld página", "%lld páginas"), p("%lld page", "%lld pages"), p("%lld Seite", "%lld Seiten"), "%lldページ", "%lld페이지", p("%lld página", "%lld páginas")),
    "%lld pages need a look, see below. Tap a page to retake it.": (
        p("Hay %lld página que revisar, mira abajo. Toca una página para volver a fotografiarla.", "Hay %lld páginas que revisar, mira abajo. Toca una página para volver a fotografiarla."),
        p("%lld page est à vérifier, voir ci-dessous. Touchez une page pour la reprendre.", "%lld pages sont à vérifier, voir ci-dessous. Touchez une page pour la reprendre."),
        p("%lld Seite solltest du dir ansehen, siehe unten. Tippe auf eine Seite, um sie neu zu fotografieren.", "%lld Seiten solltest du dir ansehen, siehe unten. Tippe auf eine Seite, um sie neu zu fotografieren."),
        "%lldページを確認してください（下を参照）。ページをタップすると撮り直せます。",
        "%lld페이지를 확인해 주세요(아래 참고). 페이지를 탭하면 다시 찍을 수 있어요.",
        p("%lld página precisa de atenção, veja abaixo. Toque numa página para fotografá-la de novo.", "%lld páginas precisam de atenção, veja abaixo. Toque numa página para fotografá-la de novo."),
    ),
    "%lld pages ready": (p("%lld página lista", "%lld páginas listas"), p("%lld page prête", "%lld pages prêtes"), p("%lld Seite fertig", "%lld Seiten fertig"), "%lldページ準備完了", "%lld페이지 준비됨", p("%lld página pronta", "%lld páginas prontas")),
    "%lld sounds": (p("%lld sonido", "%lld sonidos"), p("%lld son", "%lld sons"), p("%lld Geräusch", "%lld Geräusche"), "効果音%lld個", "효과음 %lld개", p("%lld som", "%lld sons")),
    "%lld sounds ready": (p("%lld sonido listo", "%lld sonidos listos"), p("%lld son prêt", "%lld sons prêts"), p("%lld Geräusch bereit", "%lld Geräusche bereit"), "効果音%lld個 準備完了", "효과음 %lld개 준비됨", p("%lld som pronto", "%lld sons prontos")),
    "%lld minutes": (p("%lld minuto", "%lld minutos"), p("%lld minute", "%lld minutes"), p("%lld Minute", "%lld Minuten"), "%lld分", "%lld분", p("%lld minuto", "%lld minutos")),
    "%lld stars": (p("%lld estrella", "%lld estrellas"), p("%lld étoile", "%lld étoiles"), p("%lld Stern", "%lld Sterne"), "星%lld個", "별 %lld개", p("%lld estrela", "%lld estrelas")),
    "sound": ("sonido", "son", "Geräusch", "効果音", "효과음", "som"),
    "sounds": ("sonidos", "sons", "Geräusche", "効果音", "효과음", "sons"),
    "Dog bark": ("Ladrido", "Aboiement", "Hundebellen", "犬の鳴き声", "개 짖는 소리", "Latido"),
    "Thunder": ("Trueno", "Tonnerre", "Donner", "雷", "천둥", "Trovão"),
    "Rain": ("Lluvia", "Pluie", "Regen", "雨", "비", "Chuva"),
    "%@, switched at the top of the home screen.": (
        "%@; se cambia arriba en la pantalla de inicio.", "%@ ; à changer en haut de l’écran d’accueil.", "%@ – oben auf dem Startbildschirm umschalten.",
        "%@。ホーム画面の上で切り替えられます。", "%@. 홈 화면 맨 위에서 바꿀 수 있어요.", "%@; troque no topo da tela inicial."),
    "%lld of %lld sounds on this page": (
        "%1$lld de %2$lld sonidos de esta página", "%1$lld sur %2$lld sons de cette page", "%1$lld von %2$lld Geräuschen auf dieser Seite",
        "このページの効果音 %2$lld個中 %1$lld個", "이 페이지 효과음 %2$lld개 중 %1$lld개", "%1$lld de %2$lld sons desta página"),
    "%lld on this phone": ("%lld en este teléfono", "%lld sur ce téléphone", "%lld auf diesem Telefon", "この端末で%lld回", "이 휴대폰에서 %lld회", "%lld neste telefone"),
    "+ %lld more": ("+ %lld más", "+ %lld de plus", "+ %lld weitere", "ほか%lld個", "외 %lld개", "+ %lld mais"),
    "A few seconds": ("Unos segundos", "Quelques secondes", "Ein paar Sekunden", "数秒", "몇 초", "Alguns segundos"),
    "A few seconds a page; start reading once page 1 is ready": (
        "Unos segundos por página; empieza a leer cuando la página 1 esté lista",
        "Quelques secondes par page ; commencez à lire dès que la page 1 est prête",
        "Ein paar Sekunden pro Seite; lies los, sobald Seite 1 fertig ist",
        "1ページ数秒。1ページ目ができたら読み始められます",
        "페이지마다 몇 초. 1페이지가 준비되면 바로 읽을 수 있어요",
        "Alguns segundos por página; comece a ler quando a página 1 estiver pronta"),
    "A small copy of each page photo is sent through the PageChime server to OpenAI, so sounds can come from the pictures too (rain that's drawn but not written). Neither keeps it. Turn this off to send only the words read on this phone.\n\nIf you photograph the barcode on the back, the book's sound plan is shared by its ISBN so the next family gets it ready-made: only which sounds go where, with the words as unreadable hashes. Never the text or the photos.": (
        "Una copia pequeña de cada foto de página se envía a OpenAI a través del servidor de PageChime, para que los sonidos también salgan de los dibujos (lluvia dibujada pero no escrita). Ninguno de los dos la guarda. Desactívalo para enviar solo las palabras leídas en este teléfono.\n\nSi fotografías el código de barras de la contraportada, el plan de sonidos del libro se comparte por su ISBN para que la próxima familia lo tenga listo: solo qué sonido va dónde, con las palabras como hashes ilegibles. Nunca el texto ni las fotos.",
        "Une petite copie de chaque photo de page est envoyée à OpenAI via le serveur de PageChime, pour que les sons viennent aussi des images (la pluie dessinée mais pas écrite). Aucun des deux ne la conserve. Désactivez cette option pour n’envoyer que les mots lus sur ce téléphone.\n\nSi vous photographiez le code-barres au dos, le plan sonore du livre est partagé par son ISBN pour que la famille suivante l’ait tout prêt : seulement quels sons vont où, avec les mots sous forme d’empreintes illisibles. Jamais le texte ni les photos.",
        "Eine kleine Kopie jedes Seitenfotos wird über den PageChime-Server an OpenAI geschickt, damit Geräusche auch aus den Bildern kommen können (gemalter, aber nicht beschriebener Regen). Keiner von beiden speichert sie. Schalte das aus, um nur die auf diesem Telefon gelesenen Wörter zu senden.\n\nWenn du den Barcode auf der Rückseite fotografierst, wird der Geräuschplan des Buchs über seine ISBN geteilt, damit die nächste Familie ihn fertig bekommt: nur welches Geräusch wohin gehört, die Wörter als unlesbare Hashes. Nie der Text oder die Fotos.",
        "各ページの写真の縮小版が PageChime のサーバーを通じて OpenAI に送られ、文章にはないけれど絵に描かれた音（雨など）も付けられます。どちらも保存しません。オフにすると、この端末で読み取った文字だけを送ります。\n\n裏表紙のバーコードを撮ると、この本の効果音プランが ISBN で共有され、次に撮る家庭はすぐに使えます。共有されるのはどこでどの音が鳴るかだけで、言葉は読めないハッシュになります。本文や写真は決して共有されません。",
        "각 페이지 사진의 작은 사본이 PageChime 서버를 거쳐 OpenAI로 보내져, 글에는 없지만 그림에 있는 소리(그려진 비 등)도 넣을 수 있어요. 둘 다 저장하지 않아요. 끄면 이 휴대폰에서 읽은 글자만 보내요.\n\n뒤표지 바코드를 찍으면 이 책의 효과음 계획이 ISBN으로 공유되어 다음 가족은 바로 쓸 수 있어요. 어디서 어떤 소리가 나는지만 공유되고, 단어는 읽을 수 없는 해시로 저장돼요. 본문이나 사진은 절대 공유되지 않아요.",
        "Uma cópia pequena de cada foto de página é enviada à OpenAI pelo servidor do PageChime, para que os sons também venham das ilustrações (chuva desenhada mas não escrita). Nenhum dos dois a guarda. Desative para enviar apenas as palavras lidas neste telefone.\n\nSe fotografar o código de barras da contracapa, o plano de sons do livro é compartilhado pelo ISBN para que a próxima família o receba pronto: só quais sons vão onde, com as palavras como hashes ilegíveis. Nunca o texto nem as fotos."),
    "A sound for every line, and pages follow your reading": (
        "Un sonido para cada frase, y las páginas siguen tu lectura", "Un son pour chaque phrase, et les pages suivent votre lecture", "Ein Geräusch für jede Zeile, und die Seiten folgen deinem Lesen",
        "一文ごとに効果音、ページも読むのに合わせてめくれます", "문장마다 효과음, 페이지도 읽는 대로 넘어가요", "Um som para cada frase, e as páginas acompanham a leitura"),
    "Add a new book": ("Añadir un libro", "Ajouter un livre", "Neues Buch hinzufügen", "新しい本を追加", "새 책 추가", "Adicionar um livro"),
    "Another sound": ("Otro sonido", "Un autre son", "Anderes Geräusch", "別の音", "다른 소리", "Outro som"),
    "At “%@”": ("En «%@»", "À « %@ »", "Bei „%@“", "「%@」で", "‘%@’에서", "Em “%@”"),
    "Back": ("Atrás", "Retour", "Zurück", "戻る", "뒤로", "Voltar"),
    "Back to your shelf": ("Volver a tu estantería", "Retour à votre étagère", "Zurück zum Bücherregal", "本棚に戻る", "책장으로 돌아가기", "Voltar à estante"),
    "Background": ("Fondo", "Ambiance", "Hintergrund", "背景音", "배경음", "Fundo"),
    "Best": ("El mejor", "Le meilleur", "Am besten", "いちばんおすすめ", "가장 좋음", "Melhor"),
    "Books and what you marked wrong in them stay.": (
        "Los libros y lo que marcaste como incorrecto en ellos se conservan.", "Les livres et ce que vous y avez marqué comme faux restent.", "Bücher und was du darin als falsch markiert hast, bleiben.",
        "本と、本の中で「違う」とした箇所は残ります。", "책과 책에서 ‘틀림’으로 표시한 곳은 남아 있어요.", "Os livros e o que você marcou como errado neles continuam."),
    "Cancel": ("Cancelar", "Annuler", "Abbrechen", "キャンセル", "취소", "Cancelar"),
    "Change it and this book plays your choice here. Reading doesn't stop.": (
        "Cámbialo y este libro sonará aquí con lo que elijas. La lectura no se detiene.", "Changez-le et ce livre jouera votre choix ici. La lecture ne s’arrête pas.", "Ändere es, und dieses Buch spielt hier deine Wahl. Das Lesen geht weiter.",
        "変更すると、この本のここではあなたが選んだ音が鳴ります。読み聞かせは止まりません。", "바꾸면 이 책의 이 부분에서는 고른 소리가 나요. 읽기는 멈추지 않아요.", "Mude e este livro toca aqui o que você escolher. A leitura não para."),
    "Chosen": ("Elegido", "Choisi", "Gewählt", "選択済み", "선택됨", "Escolhido"),
    "Close": ("Cerrar", "Fermer", "Schließen", "閉じる", "닫기", "Fechar"),
    "Continue": ("Continuar", "Continuer", "Weiter", "続ける", "계속", "Continuar"),
    "Couldn't download “%@”. Check the internet; it retries next time.": (
        "No se pudo descargar «%@». Revisa la conexión; se reintentará la próxima vez.", "Impossible de télécharger « %@ ». Vérifiez la connexion ; nouvel essai la prochaine fois.", "„%@“ konnte nicht geladen werden. Prüfe die Internetverbindung; beim nächsten Mal wird es erneut versucht.",
        "「%@」をダウンロードできませんでした。インターネット接続を確認してください。次回また試します。", "‘%@’을(를) 다운로드하지 못했어요. 인터넷을 확인해 주세요. 다음에 다시 시도해요.", "Não foi possível baixar “%@”. Verifique a internet; tenta de novo na próxima vez."),
    "Couldn't find this page's sounds": ("No se encontraron los sonidos de esta página", "Impossible de trouver les sons de cette page", "Die Geräusche dieser Seite wurden nicht gefunden", "このページの効果音を用意できませんでした", "이 페이지의 효과음을 준비하지 못했어요", "Não foi possível encontrar os sons desta página"),
    "Cover only": ("Solo portada", "Couverture seule", "Nur Cover", "表紙のみ", "표지만", "Só a capa"),
    "Debug log": ("Registro de depuración", "Journal de débogage", "Debug-Protokoll", "デバッグログ", "디버그 로그", "Registro de depuração"),
    "Delete": ("Eliminar", "Supprimer", "Löschen", "削除", "삭제", "Apagar"),
    "Delete all reading records": ("Eliminar todos los registros de lectura", "Supprimer tous les historiques de lecture", "Alle Leseprotokolle löschen", "読み聞かせの記録をすべて削除", "읽기 기록 모두 삭제", "Apagar todos os registros de leitura"),
    "Delete all reading records?": ("¿Eliminar todos los registros de lectura?", "Supprimer tous les historiques de lecture ?", "Alle Leseprotokolle löschen?", "読み聞かせの記録をすべて削除しますか？", "읽기 기록을 모두 삭제할까요?", "Apagar todos os registros de leitura?"),
    "Dim the screen": ("Atenuar la pantalla", "Assombrir l’écran", "Bildschirm abdunkeln", "画面を暗くする", "화면 어둡게", "Escurecer a tela"),
    "Done": ("Listo", "OK", "Fertig", "完了", "완료", "OK"),
    "Downloaded ahead, in case the story needs them": ("Descargados de antemano, por si el cuento los necesita", "Téléchargés à l’avance, au cas où l’histoire en aurait besoin", "Vorab geladen, falls die Geschichte sie braucht", "物語で使うかもしれないので先にダウンロード済み", "이야기에 나올 수 있어서 미리 다운로드했어요", "Baixados antes, caso a história precise"),
    "Downloading sounds… %lld of %lld": ("Descargando sonidos… %1$lld de %2$lld", "Téléchargement des sons… %1$lld sur %2$lld", "Geräusche werden geladen … %1$lld von %2$lld", "効果音をダウンロード中… %1$lld/%2$lld", "효과음 다운로드 중… %1$lld/%2$lld", "Baixando sons… %1$lld de %2$lld"),
    "Downloading…": ("Descargando…", "Téléchargement…", "Wird geladen …", "ダウンロード中…", "다운로드 중…", "Baixando…"),
    "Each page's words and a small copy of it (pictures can be turned off in Settings)": (
        "Las palabras de cada página y una copia pequeña (las imágenes se pueden desactivar en Ajustes)", "Les mots de chaque page et une petite copie (les images peuvent être désactivées dans Réglages)", "Die Wörter jeder Seite und eine kleine Kopie davon (Bilder lassen sich in den Einstellungen ausschalten)",
        "各ページの文字と縮小画像（画像は設定でオフにできます）", "페이지마다 글자와 작은 사본(그림은 설정에서 끌 수 있어요)", "As palavras de cada página e uma cópia pequena (as imagens podem ser desativadas em Ajustes)"),
    "Every book works like this: sounds play as you read the words.": (
        "Así funciona con cualquier libro: los sonidos suenan al leer las palabras.", "Ça marche ainsi avec chaque livre : les sons jouent quand vous lisez les mots.", "So funktioniert jedes Buch: Die Geräusche spielen, während du die Wörter liest.",
        "どの本でもこのように、読んだところで音が鳴ります。", "어떤 책이든 이렇게, 읽는 곳에서 소리가 나요.", "Todo livro funciona assim: os sons tocam conforme você lê as palavras."),
    "Every page": ("Todas las páginas", "Toutes les pages", "Jede Seite", "全ページ", "모든 페이지", "Todas as páginas"),
    "Every page works best: sounds play right on the word. Just the cover takes seconds. Lay the page flat in good light.": (
        "Todas las páginas funciona mejor: los sonidos suenan justo en la palabra. Solo la portada lleva segundos. Pon la página plana y con buena luz.",
        "Toutes les pages, c’est le mieux : les sons jouent pile sur le mot. La couverture seule prend quelques secondes. Posez la page bien à plat, avec une bonne lumière.",
        "Jede Seite funktioniert am besten: Die Geräusche kommen genau beim Wort. Nur das Cover dauert Sekunden. Leg die Seite flach hin, bei gutem Licht.",
        "全ページ撮るのがいちばん：その言葉ぴったりで音が鳴ります。表紙だけなら数秒。ページは平らにして明るい場所で。",
        "모든 페이지를 찍으면 가장 좋아요. 그 단어에서 바로 소리가 나요. 표지만은 몇 초면 돼요. 페이지를 평평하게, 밝은 곳에서 찍어 주세요.",
        "Todas as páginas funciona melhor: os sons tocam bem na palavra. Só a capa leva segundos. Deixe a página plana e com boa luz."),
    "Fastest": ("El más rápido", "Le plus rapide", "Am schnellsten", "いちばん速い", "가장 빠름", "Mais rápido"),
    "Finding the sounds…": ("Buscando los sonidos…", "Recherche des sons…", "Geräusche werden gesucht …", "効果音を準備中…", "효과음 준비 중…", "Procurando os sons…"),
    "Finding the sounds… %lld of %lld pages": ("Buscando los sonidos… %1$lld de %2$lld páginas", "Recherche des sons… %1$lld pages sur %2$lld", "Geräusche werden gesucht … %1$lld von %2$lld Seiten", "効果音を準備中… %1$lld/%2$lldページ", "효과음 준비 중… %1$lld/%2$lld페이지", "Procurando os sons… %1$lld de %2$lld páginas"),
    "First let PageChime get to know the book you're about to read, then read it aloud to your child as you always do.": (
        "Primero deja que PageChime conozca el libro que vas a leer y luego léelo en voz alta a tu hijo como siempre.",
        "Laissez d’abord PageChime découvrir le livre que vous allez lire, puis lisez-le à voix haute à votre enfant comme d’habitude.",
        "Lass PageChime zuerst das Buch kennenlernen, das du gleich liest, und lies es dann deinem Kind wie immer vor.",
        "まず、これから読む本を PageChime に教えてから、いつもどおりお子さんに読み聞かせてください。",
        "먼저 읽을 책을 PageChime에 알려 준 다음, 평소처럼 아이에게 소리 내어 읽어 주세요.",
        "Primeiro deixe o PageChime conhecer o livro que você vai ler e depois leia em voz alta para seu filho, como sempre."),
    "First time for “%@”: downloading, it plays as soon as it's here.": (
        "Primera vez para «%@»: se está descargando y sonará en cuanto llegue.", "Première fois pour « %@ » : téléchargement, il jouera dès qu’il sera là.", "Zum ersten Mal „%@“: wird geladen und spielt, sobald es da ist.",
        "「%@」は初めてなのでダウンロード中です。届いたらすぐ鳴ります。", "‘%@’은(는) 처음이라 다운로드 중이에요. 도착하면 바로 재생돼요.", "Primeira vez de “%@”: baixando, toca assim que chegar."),
    "Following your reading": ("Siguiendo tu lectura", "Suit votre lecture", "Folgt deinem Lesen", "読むのに合わせてページ送り", "읽는 대로 페이지 넘김", "Acompanhando a leitura"),
    "For the best results": ("Para el mejor resultado", "Pour un meilleur résultat", "Für das beste Ergebnis", "うまく使うコツ", "이렇게 쓰면 가장 좋아요", "Para o melhor resultado"),
    "From the cover": ("Desde la portada", "D’après la couverture", "Vom Cover", "表紙から", "표지에서", "Pela capa"),
    "From the picture": ("Del dibujo", "D’après l’image", "Aus dem Bild", "絵から", "그림에서", "Da ilustração"),
    "Get started": ("Empezar", "Commencer", "Los geht’s", "はじめる", "시작하기", "Começar"),
    "Getting to know the whole book…": ("Conociendo el libro entero…", "Découverte du livre entier…", "Das ganze Buch wird erfasst …", "本全体を把握中…", "책 전체를 파악하는 중…", "Conhecendo o livro inteiro…"),
    "Heard": ("Oído", "Entendu", "Gehört", "聞き取った言葉", "들은 말", "Ouvido"),
    "Heard nothing? Check that silent mode is off and the volume is up, then read it again.": (
        "¿No oíste nada? Comprueba que el modo silencio está desactivado y el volumen alto, y léelo otra vez.", "Rien entendu ? Vérifiez que le mode silencieux est désactivé et le volume monté, puis relisez.", "Nichts gehört? Prüfe, ob der Stummmodus aus und die Lautstärke hoch ist, und lies es noch einmal.",
        "何も聞こえませんか？消音モードがオフで音量が上がっているか確認して、もう一度読んでください。", "아무 소리도 안 들리나요? 무음 모드가 꺼져 있고 음량이 올라가 있는지 확인한 뒤 다시 읽어 주세요.", "Não ouviu nada? Verifique se o modo silencioso está desativado e o volume alto, e leia de novo."),
    "Highlighted words start each sound": ("Las palabras resaltadas activan cada sonido", "Les mots surlignés déclenchent chaque son", "Markierte Wörter lösen die Geräusche aus", "ハイライトされた言葉で音が鳴ります", "강조된 단어에서 소리가 나요", "As palavras destacadas disparam cada som"),
    "How are the three ways different?": ("¿En qué se diferencian las tres formas?", "Quelle différence entre les trois façons ?", "Was unterscheidet die drei Arten?", "3つの読み方の違いは？", "세 가지 읽기 방법은 뭐가 다른가요?", "Qual a diferença entre as três formas?"),
    "How to use PageChime": ("Cómo usar PageChime", "Comment utiliser PageChime", "So nutzt du PageChime", "PageChime の使い方", "PageChime 사용법", "Como usar o PageChime"),
    "How was it tonight?": ("¿Qué tal ha ido esta noche?", "C’était comment ce soir ?", "Wie war es heute Abend?", "今夜はどうでしたか？", "오늘 밤은 어땠나요?", "Como foi hoje à noite?"),
    "ISBN %@ · %lld of %lld pages ready-made from families who photographed this book": (
        "ISBN %1$@ · %2$lld de %3$lld páginas ya preparadas por familias que fotografiaron este libro", "ISBN %1$@ · %2$lld pages sur %3$lld déjà prêtes grâce aux familles qui ont photographié ce livre", "ISBN %1$@ · %2$lld von %3$lld Seiten fertig von Familien, die dieses Buch fotografiert haben",
        "ISBN %1$@ · %3$lldページ中%2$lldページは、この本を撮ったほかの家庭が用意したものです", "ISBN %1$@ · %3$lld페이지 중 %2$lld페이지는 이 책을 찍은 다른 가족이 준비한 것이에요", "ISBN %1$@ · %2$lld de %3$lld páginas já prontas por famílias que fotografaram este livro"),
    "ISBN %@ · this book's sounds will be ready-made for the next family (sound choices only, never its words)": (
        "ISBN %@ · los sonidos de este libro estarán listos para la próxima familia (solo la elección de sonidos, nunca sus palabras)", "ISBN %@ · les sons de ce livre seront prêts pour la famille suivante (seulement le choix des sons, jamais ses mots)", "ISBN %@ · die Geräusche dieses Buchs sind für die nächste Familie fertig (nur die Auswahl der Geräusche, nie seine Wörter)",
        "ISBN %@ · この本の効果音は次に撮る家庭がすぐ使えます（音の選び方だけで、本文は含みません）", "ISBN %@ · 이 책의 효과음은 다음 가족이 바로 쓸 수 있어요(소리 선택만, 본문은 포함하지 않아요)", "ISBN %@ · os sons deste livro estarão prontos para a próxima família (só a escolha dos sons, nunca as palavras)"),
    "If another family shared this book, about as good as every page. If not, guessed from the cover, and better each time you read it": (
        "Si otra familia compartió este libro, casi como todas las páginas. Si no, adivinados por la portada, y mejor cada vez que lo leas",
        "Si une autre famille a partagé ce livre, presque aussi bien que toutes les pages. Sinon, devinés d’après la couverture, et meilleurs à chaque lecture",
        "Hat eine andere Familie dieses Buch geteilt, fast so gut wie jede Seite. Sonst vom Cover geraten und mit jedem Lesen besser",
        "ほかの家庭が共有済みなら全ページとほぼ同じ。まだなら表紙から推測し、読むたびに良くなります",
        "다른 가족이 공유했다면 모든 페이지와 거의 같아요. 아니면 표지로 추측하고, 읽을수록 좋아져요",
        "Se outra família compartilhou este livro, quase tão bom quanto todas as páginas. Se não, adivinhados pela capa, e melhores a cada leitura"),
    "If another family shared this book, about as good as every page. If not, guessed from the cover; in %@ those sounds wait for AI, so they come a little late": (
        "Si otra familia compartió este libro, casi como todas las páginas. Si no, adivinados por la portada; en %@ esos sonidos esperan a la IA y llegan un poco tarde",
        "Si une autre famille a partagé ce livre, presque aussi bien que toutes les pages. Sinon, devinés d’après la couverture ; en %@ ces sons attendent l’IA et arrivent un peu en retard",
        "Hat eine andere Familie dieses Buch geteilt, fast so gut wie jede Seite. Sonst vom Cover geraten; auf %@ warten diese Geräusche auf die KI und kommen etwas später",
        "ほかの家庭が共有済みなら全ページとほぼ同じ。まだなら表紙から推測しますが、%@ ではその音は AI を待つので少し遅れます",
        "다른 가족이 공유했다면 모든 페이지와 거의 같아요. 아니면 표지로 추측하는데, %@에서는 그 소리가 AI를 기다려서 조금 늦게 나요",
        "Se outra família compartilhou este livro, quase tão bom quanto todas as páginas. Se não, adivinhados pela capa; em %@ esses sons esperam pela IA e chegam um pouco atrasados"),
    "If your words keep appearing but a sound doesn't play, PageChime heard you but found no sound for it. If they stop appearing while you read, recognition is stuck and restarts by itself. Anything else that keeps a sound from playing (downloading, no internet, no sound for it yet) is explained under the words.\n\nSpeech on this phone is faster and steadier, and works without internet. Turn it off if words are often misheard. Applies from the next reading.": (
        "Si tus palabras siguen apareciendo pero no suena nada, PageChime te oyó pero no encontró un sonido. Si dejan de aparecer mientras lees, el reconocimiento se atascó y se reinicia solo. Cualquier otra cosa que impida un sonido (descarga, sin internet, aún no hay sonido) se explica bajo las palabras.\n\nEl reconocimiento en este teléfono es más rápido y estable, y funciona sin internet. Desactívalo si a menudo entiende mal las palabras. Se aplica desde la próxima lectura.",
        "Si vos mots continuent d’apparaître mais qu’aucun son ne joue, PageChime vous a entendu sans trouver de son. S’ils cessent d’apparaître pendant la lecture, la reconnaissance est bloquée et redémarre d’elle-même. Tout autre empêchement (téléchargement, pas d’internet, pas encore de son) est expliqué sous les mots.\n\nLa reconnaissance sur ce téléphone est plus rapide et plus stable, et marche sans internet. Désactivez-la si les mots sont souvent mal compris. S’applique à la prochaine lecture.",
        "Wenn deine Wörter weiter erscheinen, aber kein Geräusch kommt, hat PageChime dich gehört, aber kein Geräusch dafür gefunden. Hören sie beim Lesen auf zu erscheinen, hängt die Erkennung und startet von selbst neu. Alles andere, was ein Geräusch verhindert (Laden, kein Internet, noch kein Geräusch), steht unter den Wörtern.\n\nDie Erkennung auf diesem Telefon ist schneller und stabiler und geht ohne Internet. Schalte sie aus, wenn Wörter oft falsch verstanden werden. Gilt ab dem nächsten Lesen.",
        "言葉が表示され続けるのに音が鳴らないときは、聞き取れたけれど合う音が見つからなかったということです。読んでいる途中で言葉が表示されなくなったら、音声認識が止まっていて自動で再起動します。そのほかの理由（ダウンロード中、ネットなし、まだ音がない）は言葉の下に表示されます。\n\nこの端末での音声認識は速くて安定し、ネットなしでも使えます。聞き間違いが多いときはオフにしてください。次の読み聞かせから反映されます。",
        "글자가 계속 나오는데 소리가 안 나면, 들었지만 맞는 소리를 못 찾은 거예요. 읽는 중에 글자가 더 안 나오면 인식이 멈춘 것이고 저절로 다시 시작돼요. 그 밖에 소리가 안 나는 이유(다운로드 중, 인터넷 없음, 아직 소리 없음)는 글자 아래에 나와요.\n\n이 휴대폰에서 인식하면 더 빠르고 안정적이고 인터넷 없이도 돼요. 자주 잘못 알아들으면 꺼 주세요. 다음 읽기부터 적용돼요.",
        "Se suas palavras continuam aparecendo mas nenhum som toca, o PageChime ouviu você mas não achou um som. Se elas param de aparecer durante a leitura, o reconhecimento travou e reinicia sozinho. Qualquer outra coisa que impeça um som (baixando, sem internet, ainda sem som) é explicada abaixo das palavras.\n\nO reconhecimento neste telefone é mais rápido e estável e funciona sem internet. Desative se as palavras forem mal entendidas com frequência. Vale a partir da próxima leitura."),
    "It gets better": ("Cada vez mejor", "De mieux en mieux", "Es wird immer besser", "読むほど良くなる", "읽을수록 좋아져요", "Cada vez melhor"),
    "It played at “%@”. ": ("Sonó en «%@». ", "Il a joué à « %@ ». ", "Es spielte bei „%@“. ", "「%@」で鳴りました。", "‘%@’에서 났어요. ", "Tocou em “%@”. "),
    "Just photograph the cover. The book goes on your shelf, and its sounds get ready before you read.": (
        "Basta con fotografiar la portada. El libro va a tu estantería y sus sonidos se preparan antes de leer.", "Photographiez simplement la couverture. Le livre va sur votre étagère et ses sons sont prêts avant la lecture.", "Fotografiere einfach das Cover. Das Buch kommt in dein Regal, und seine Geräusche sind bereit, bevor du liest.",
        "表紙を撮るだけでOK。本は本棚に残り、読む前に効果音が用意されます。", "표지만 찍으면 돼요. 책이 책장에 남고, 읽기 전에 효과음이 준비돼요.", "É só fotografar a capa. O livro vai para a sua estante e os sons ficam prontos antes de ler."),
    "In %@, reading without photos has to wait for AI, so sounds come late. Just photograph the cover: the book goes on your shelf, and its sounds get ready before you read.": (
        "En %@, leer sin fotos tiene que esperar a la IA, así que los sonidos llegan tarde. Basta con fotografiar la portada: el libro va a tu estantería y sus sonidos se preparan antes de leer.",
        "En %@, lire sans photos oblige à attendre l’IA, donc les sons arrivent en retard. Photographiez simplement la couverture : le livre va sur votre étagère et ses sons sont prêts avant la lecture.",
        "Auf %@ muss Lesen ohne Fotos auf die KI warten, deshalb kommen die Geräusche spät. Fotografiere einfach das Cover: Das Buch kommt in dein Regal, und seine Geräusche sind bereit, bevor du liest.",
        "%@ で写真なしで読むと AI を待つので、音が遅れます。表紙を撮るだけでOK：本は本棚に残り、読む前に効果音が用意されます。",
        "%@로 사진 없이 읽으면 AI를 기다려야 해서 소리가 늦어요. 표지만 찍으면 돼요. 책이 책장에 남고, 읽기 전에 효과음이 준비돼요.",
        "Em %@, ler sem fotos precisa esperar pela IA, então os sons chegam atrasados. É só fotografar a capa: o livro vai para a sua estante e os sons ficam prontos antes de ler."),
    "Just played: %@": ("Acaba de sonar: %@", "Vient de jouer : %@", "Gerade gespielt: %@", "今鳴った音：%@", "방금 난 소리: %@", "Acabou de tocar: %@"),
    "Just the cover": ("Solo la portada", "Juste la couverture", "Nur das Cover", "表紙だけ", "표지만", "Só a capa"),
    "Keep the phone beside the book": ("Deja el teléfono junto al libro", "Gardez le téléphone près du livre", "Leg das Telefon neben das Buch", "スマホは本のそばに", "휴대폰은 책 옆에 두세요", "Deixe o telefone ao lado do livro"),
    "Last sound": ("Último sonido", "Dernier son", "Letztes Geräusch", "さっきの音", "방금 소리", "Último som"),
    "Least effective": ("El menos eficaz", "Le moins efficace", "Am wenigsten wirksam", "効果はいちばん低い", "효과가 가장 낮음", "Menos eficaz"),
    "Least effective: plays on keywords only, often a beat late": (
        "El menos eficaz: solo suena con palabras clave, a menudo con retraso", "Le moins efficace : ne joue que sur des mots-clés, souvent avec un temps de retard", "Am wenigsten wirksam: spielt nur bei Stichwörtern, oft etwas zu spät",
        "効果はいちばん低い：キーワードだけで鳴り、少し遅れがち", "효과가 가장 낮음: 키워드에만 반응하고 자주 조금 늦어요", "Menos eficaz: só toca com palavras-chave, muitas vezes um pouco atrasado"),
    "Least effective in %@: no keyword list yet, so most sounds wait for AI and come late": (
        "El menos eficaz en %@: aún no hay lista de palabras clave, así que la mayoría de los sonidos esperan a la IA y llegan tarde",
        "Le moins efficace en %@ : pas encore de liste de mots-clés, donc la plupart des sons attendent l’IA et arrivent en retard",
        "Am wenigsten wirksam auf %@: noch keine Stichwortliste, die meisten Geräusche warten auf die KI und kommen spät",
        "%@ では効果はいちばん低い：キーワード表がまだないので、ほとんどの音は AI を待って遅れます",
        "%@에서는 효과가 가장 낮아요: 아직 키워드 목록이 없어서 대부분의 소리가 AI를 기다려 늦게 나요",
        "Menos eficaz em %@: ainda sem lista de palavras-chave, então a maioria dos sons espera pela IA e chega atrasada"),
    "Listening": ("Escuchando", "À l’écoute", "Hört zu", "聞いています", "듣는 중", "Ouvindo"),
    "Listening…": ("Escuchando…", "À l’écoute…", "Hört zu …", "聞いています…", "듣는 중…", "Ouvindo…"),
    "Lost the page · tap to pick it": ("Página perdida · toca para elegirla", "Page perdue · touchez pour la choisir", "Seite verloren · tippen zum Auswählen", "ページを見失いました · タップして選ぶ", "페이지를 놓쳤어요 · 탭해서 고르기", "Página perdida · toque para escolher"),
    "Match the book's language": ("Elige el idioma del libro", "Choisissez la langue du livre", "Wähle die Sprache des Buchs", "本の言語に合わせる", "책의 언어에 맞추기", "Escolha o idioma do livro"),
    "Next page": ("Página siguiente", "Page suivante", "Nächste Seite", "次のページ", "다음 페이지", "Próxima página"),
    "Next time “%@” plays there instead of “%@”.": (
        "La próxima vez sonará «%1$@» ahí en lugar de «%2$@».", "La prochaine fois, « %1$@ » jouera à cet endroit au lieu de « %2$@ ».", "Nächstes Mal spielt dort „%1$@“ statt „%2$@“.",
        "次回はそこで「%2$@」ではなく「%1$@」が鳴ります。", "다음에는 그곳에서 ‘%2$@’ 대신 ‘%1$@’이(가) 나요.", "Na próxima vez, “%1$@” toca ali no lugar de “%2$@”."),
    "Next, PageChime asks to use the microphone and speech recognition.": (
        "A continuación, PageChime pedirá usar el micrófono y el reconocimiento de voz.", "Ensuite, PageChime demandera l’accès au micro et à la reconnaissance vocale.", "Als Nächstes fragt PageChime nach Mikrofon und Spracherkennung.",
        "次に、マイクと音声認識の使用許可を求めます。", "다음으로 마이크와 음성 인식 사용 권한을 요청해요.", "Em seguida, o PageChime pede para usar o microfone e o reconhecimento de fala."),
    "No internet: in %@ sounds come from AI, so they return once you're online.": (
        "Sin internet: en %@ los sonidos vienen de la IA, así que volverán cuando tengas conexión.", "Pas d’internet : en %@, les sons viennent de l’IA, ils reviendront une fois en ligne.", "Kein Internet: Auf %@ kommen die Geräusche von der KI, sie sind wieder da, sobald du online bist.",
        "ネットにつながっていません。%@ では音は AI から来るので、つながると戻ります。", "인터넷이 없어요. %@에서는 소리가 AI에서 오니까 연결되면 다시 나요.", "Sem internet: em %@ os sons vêm da IA, então voltam quando você estiver online."),
    "No internet: sounds on this phone still play, the rest return once you're online.": (
        "Sin internet: los sonidos que ya están en este teléfono suenan; el resto vuelve con la conexión.", "Pas d’internet : les sons déjà sur ce téléphone jouent, les autres reviendront une fois en ligne.", "Kein Internet: Geräusche auf diesem Telefon spielen weiter, der Rest kommt zurück, sobald du online bist.",
        "ネットにつながっていません。端末にある音はそのまま鳴り、ほかはつながると戻ります。", "인터넷이 없어요. 휴대폰에 있는 소리는 그대로 나고, 나머지는 연결되면 돌아와요.", "Sem internet: os sons que estão no telefone continuam tocando; o resto volta quando estiver online."),
    "No keyword list for %@ yet: sounds come from AI, a little late": (
        "Aún no hay lista de palabras clave en %@: los sonidos vienen de la IA, con algo de retraso", "Pas encore de liste de mots-clés en %@ : les sons viennent de l’IA, un peu en retard", "Noch keine Stichwortliste auf %@: Die Geräusche kommen von der KI, etwas später",
        "%@ のキーワード表はまだありません：音は AI から来るので少し遅れます", "%@ 키워드 목록이 아직 없어요: 소리는 AI에서 와서 조금 늦어요", "Ainda sem lista de palavras-chave em %@: os sons vêm da IA, um pouco atrasados"),
    "No need to slow down. The screen dims itself so it won't light up the room.": (
        "No hace falta ir más despacio. La pantalla se atenúa sola para no iluminar la habitación.", "Pas besoin de ralentir. L’écran s’assombrit tout seul pour ne pas éclairer la pièce.", "Du musst nicht langsamer lesen. Der Bildschirm dunkelt sich selbst ab, damit er das Zimmer nicht erhellt.",
        "ゆっくり読む必要はありません。画面は自動で暗くなるので、部屋を明るくしません。", "천천히 읽지 않아도 돼요. 화면이 저절로 어두워져서 방을 밝히지 않아요.", "Não precisa ler devagar. A tela escurece sozinha para não iluminar o quarto."),
    "No sound for this part yet. Noted for a future update.": (
        "Aún no hay sonido para esta parte. Anotado para una actualización.", "Pas encore de son pour ce passage. Noté pour une prochaine mise à jour.", "Für diese Stelle gibt es noch kein Geräusch. Für ein künftiges Update notiert.",
        "この部分に合う音はまだありません。今後のために記録しました。", "이 부분에 맞는 소리가 아직 없어요. 다음 업데이트를 위해 기록했어요.", "Ainda não há som para esta parte. Anotado para uma atualização futura."),
    "No sound for “%@” yet. Noted for a future update.": (
        "Aún no hay sonido para «%@». Anotado para una actualización.", "Pas encore de son pour « %@ ». Noté pour une prochaine mise à jour.", "Für „%@“ gibt es noch kein Geräusch. Für ein künftiges Update notiert.",
        "「%@」の音はまだありません。今後のために記録しました。", "‘%@’ 소리가 아직 없어요. 다음 업데이트를 위해 기록했어요.", "Ainda não há som para “%@”. Anotado para uma atualização futura."),
    "No sound here": ("Sin sonido aquí", "Pas de son ici", "Hier kein Geräusch", "ここは音なし", "여기는 소리 없음", "Sem som aqui"),
    "No sounds on this page": ("No hay sonidos en esta página", "Aucun son sur cette page", "Keine Geräusche auf dieser Seite", "このページには効果音がありません", "이 페이지에는 효과음이 없어요", "Nenhum som nesta página"),
    "No words found. Keyword sounds still play here; retake it if the photo is blurry.": (
        "No se encontraron palabras. Aquí siguen sonando las palabras clave; vuelve a fotografiarla si la foto está borrosa.", "Aucun mot trouvé. Les sons par mots-clés jouent quand même ici ; reprenez la photo si elle est floue.", "Keine Wörter gefunden. Stichwort-Geräusche spielen hier trotzdem; fotografiere neu, wenn das Foto unscharf ist.",
        "文字が見つかりません。キーワードの音はここでも鳴ります。写真がぼやけていたら撮り直してください。", "글자를 찾지 못했어요. 키워드 소리는 여기서도 나요. 사진이 흐리면 다시 찍어 주세요.", "Nenhuma palavra encontrada. Os sons por palavra-chave ainda tocam aqui; tire de novo se a foto estiver borrada."),
    "No words were found on this page.": ("No se encontraron palabras en esta página.", "Aucun mot trouvé sur cette page.", "Auf dieser Seite wurden keine Wörter gefunden.", "このページには文字が見つかりませんでした。", "이 페이지에서 글자를 찾지 못했어요.", "Nenhuma palavra foi encontrada nesta página."),
    "No words, and nothing in the picture to hear": ("Sin palabras y nada que oír en el dibujo", "Pas de mots, et rien à entendre dans l’image", "Keine Wörter und nichts im Bild zu hören", "文字がなく、絵にも音になるものがありません", "글자가 없고 그림에도 소리 날 것이 없어요", "Sem palavras e nada para ouvir na ilustração"),
    "No words; sounds chosen from the picture": ("Sin palabras; sonidos elegidos por el dibujo", "Pas de mots ; sons choisis d’après l’image", "Keine Wörter; Geräusche aus dem Bild gewählt", "文字なし。絵から音を選びました", "글자 없음. 그림을 보고 소리를 골랐어요", "Sem palavras; sons escolhidos pela ilustração"),
    "None": ("Ninguna", "Aucune", "Keine", "なし", "없음", "Nenhuma"),
    "Not downloaded": ("No descargado", "Non téléchargé", "Nicht geladen", "ダウンロードできませんでした", "다운로드 안 됨", "Não baixado"),
    "Not kept on your shelf": ("No se guarda en tu estantería", "Pas gardé sur votre étagère", "Nicht in deinem Regal gespeichert", "本棚には残りません", "책장에 남지 않아요", "Não fica na sua estante"),
    "Not listening": ("Sin escuchar", "Pas à l’écoute", "Hört nicht zu", "停止中", "듣고 있지 않음", "Sem ouvir"),
    "One photo per page. A sound for every line, and pages follow your reading.": (
        "Una foto por página. Un sonido para cada frase, y las páginas siguen tu lectura.", "Une photo par page. Un son pour chaque phrase, et les pages suivent votre lecture.", "Ein Foto pro Seite. Ein Geräusch für jede Zeile, und die Seiten folgen deinem Lesen.",
        "1ページに1枚。一文ごとに効果音、ページも読むのに合わせてめくれます。", "페이지마다 한 장. 문장마다 효과음, 페이지도 읽는 대로 넘어가요.", "Uma foto por página. Um som para cada frase, e as páginas acompanham a leitura."),
    "Only this book changes, on this phone.": ("Solo cambia este libro, en este teléfono.", "Seul ce livre change, sur ce téléphone.", "Nur dieses Buch ändert sich, auf diesem Telefon.", "変わるのはこの本だけ、この端末だけです。", "이 책만, 이 휴대폰에서만 바뀌어요.", "Só este livro muda, neste telefone."),
    "Open Settings": ("Abrir Ajustes", "Ouvrir Réglages", "Einstellungen öffnen", "設定を開く", "설정 열기", "Abrir Ajustes"),
    "Page %lld": ("Página %lld", "Page %lld", "Seite %lld", "%lldページ", "%lld페이지", "Página %lld"),
    "Page %lld of %lld": ("Página %1$lld de %2$lld", "Page %1$lld sur %2$lld", "Seite %1$lld von %2$lld", "%1$lld / %2$lldページ", "%1$lld / %2$lld페이지", "Página %1$lld de %2$lld"),
    "Page %lld: ": ("Página %lld: ", "Page %lld : ", "Seite %lld: ", "%lldページ：", "%lld페이지: ", "Página %lld: "),
    "Page 1 is almost ready…": ("La página 1 está casi lista…", "La page 1 est presque prête…", "Seite 1 ist fast fertig …", "1ページ目はもうすぐ…", "1페이지가 곧 준비돼요…", "A página 1 está quase pronta…"),
    "PageChime needs the microphone and speech recognition to follow your reading.": (
        "PageChime necesita el micrófono y el reconocimiento de voz para seguir tu lectura.", "PageChime a besoin du micro et de la reconnaissance vocale pour suivre votre lecture.", "PageChime braucht Mikrofon und Spracherkennung, um deinem Lesen zu folgen.",
        "読み聞かせについていくには、マイクと音声認識の許可が必要です。", "읽는 것을 따라가려면 마이크와 음성 인식 권한이 필요해요.", "O PageChime precisa do microfone e do reconhecimento de fala para acompanhar sua leitura."),
    "PageChime needs to hear you read": ("PageChime necesita oírte leer", "PageChime doit vous entendre lire", "PageChime muss dich lesen hören", "PageChime には読む声が必要です", "PageChime이 읽는 소리를 들어야 해요", "O PageChime precisa ouvir você ler"),
    "Pause": ("Pausa", "Pause", "Pause", "一時停止", "일시정지", "Pausar"),
    "Paused": ("En pausa", "En pause", "Pausiert", "一時停止中", "일시정지됨", "Pausado"),
    "Photograph every page": ("Fotografiar todas las páginas", "Photographier toutes les pages", "Jede Seite fotografieren", "全ページを撮る", "모든 페이지 찍기", "Fotografar todas as páginas"),
    "Photograph every page instead": ("Fotografiar todas las páginas", "Photographier plutôt toutes les pages", "Stattdessen jede Seite fotografieren", "全ページ撮影に切り替える", "대신 모든 페이지 찍기", "Fotografar todas as páginas"),
    "Photograph more pages": ("Fotografiar más páginas", "Photographier d’autres pages", "Weitere Seiten fotografieren", "続けて撮る", "더 찍기", "Fotografar mais páginas"),
    "Photograph the book": ("Fotografiar el libro", "Photographier le livre", "Buch fotografieren", "本を撮る", "책 찍기", "Fotografar o livro"),
    "Photograph the book first": ("Primero fotografía el libro", "Photographiez d’abord le livre", "Fotografiere zuerst das Buch", "まず本を撮る", "먼저 책을 찍어 주세요", "Fotografe o livro primeiro"),
    "Photograph the cover": ("Fotografiar la portada", "Photographier la couverture", "Cover fotografieren", "表紙を撮る", "표지 찍기", "Fotografar a capa"),
    "Photographing the book": ("Fotografiar el libro", "Photographier le livre", "Das Buch fotografieren", "本の撮影", "책 찍기", "Fotografar o livro"),
    "Photos": ("Fotos", "Photos", "Fotos", "撮るもの", "찍을 것", "Fotos"),
    "Pick the language the book is written in.": ("Elige el idioma en que está escrito el libro.", "Choisissez la langue dans laquelle le livre est écrit.", "Wähle die Sprache, in der das Buch geschrieben ist.", "本が書かれている言語を選んでください。", "책이 쓰인 언어를 골라 주세요.", "Escolha o idioma em que o livro está escrito."),
    "Played": ("Sonó", "Joué", "Gespielt", "再生済み", "재생됨", "Tocou"),
    "Plays next time": ("Sonará la próxima vez", "Jouera la prochaine fois", "Spielt nächstes Mal", "次回鳴ります", "다음에 재생돼요", "Toca na próxima vez"),
    "Plays on keywords only, often a beat late": ("Solo suena con palabras clave, a menudo con retraso", "Ne joue que sur des mots-clés, souvent avec un temps de retard", "Spielt nur bei Stichwörtern, oft etwas zu spät", "キーワードだけで鳴り、少し遅れがち", "키워드에만 반응하고 자주 조금 늦어요", "Só toca com palavras-chave, muitas vezes um pouco atrasado"),
    "%@ has no keyword list yet: most sounds wait for AI and come late, and none play offline": (
        "%@ aún no tiene lista de palabras clave: la mayoría de los sonidos esperan a la IA, llegan tarde y no suenan sin conexión",
        "%@ n’a pas encore de liste de mots-clés : la plupart des sons attendent l’IA, arrivent en retard et ne jouent pas hors ligne",
        "Für %@ gibt es noch keine Stichwortliste: Die meisten Geräusche warten auf die KI, kommen spät und spielen nicht offline",
        "%@ にはまだキーワード表がありません：ほとんどの音は AI を待つので遅れ、オフラインでは鳴りません",
        "%@에는 아직 키워드 목록이 없어요: 대부분의 소리가 AI를 기다려 늦게 나고, 오프라인에서는 나지 않아요",
        "%@ ainda não tem lista de palavras-chave: a maioria dos sons espera pela IA, chega atrasada e não toca offline"),
    "Previous page": ("Página anterior", "Page précédente", "Vorherige Seite", "前のページ", "이전 페이지", "Página anterior"),
    "Privacy": ("Privacidad", "Confidentialité", "Datenschutz", "プライバシー", "개인정보", "Privacidade"),
    "Read aloud": ("Lee en voz alta", "Lisez à voix haute", "Lies laut vor", "声に出して読む", "소리 내어 읽기", "Leia em voz alta"),
    "Read the way you always do": ("Lee como siempre", "Lisez comme d’habitude", "Lies wie immer", "いつもどおりに読む", "평소처럼 읽으세요", "Leia como sempre"),
    "Read this line out loud.": ("Lee esta frase en voz alta.", "Lisez cette phrase à voix haute.", "Lies diesen Satz laut vor.", "この文を声に出して読んでください。", "이 문장을 소리 내어 읽어 보세요.", "Leia esta frase em voz alta."),
    "Read without photographing": ("Leer sin fotografiar", "Lire sans photographier", "Ohne Fotos lesen", "撮らずに読む", "찍지 않고 읽기", "Ler sem fotografar"),
    "Read without photos anyway": ("Leer sin fotos de todos modos", "Lire quand même sans photos", "Trotzdem ohne Fotos lesen", "それでも撮らずに読む", "그래도 사진 없이 읽기", "Ler sem fotos mesmo assim"),
    "Reading": ("Leyendo", "Lecture", "Lesen", "読み聞かせ中", "읽는 중", "Lendo"),
    "Reading doesn't stop.": ("La lectura no se detiene.", "La lecture ne s’arrête pas.", "Das Lesen geht weiter.", "読み聞かせは止まりません。", "읽기는 멈추지 않아요.", "A leitura não para."),
    "Reading language": ("Idioma de lectura", "Langue de lecture", "Lesesprache", "読む言語", "읽기 언어", "Idioma de leitura"),
    "Reading language: %@": ("Idioma de lectura: %@", "Langue de lecture : %@", "Lesesprache: %@", "読む言語：%@", "읽기 언어: %@", "Idioma de leitura: %@"),
    "Reading records": ("Registros de lectura", "Historique de lecture", "Leseprotokolle", "読み聞かせの記録", "읽기 기록", "Registros de leitura"),
    "Reading the cover, looking the book up…": ("Leyendo la portada, buscando el libro…", "Lecture de la couverture, recherche du livre…", "Cover wird gelesen, Buch wird gesucht …", "表紙を読み取って本を探しています…", "표지를 읽고 책을 찾는 중…", "Lendo a capa, procurando o livro…"),
    "Reading the text…": ("Leyendo el texto…", "Lecture du texte…", "Text wird gelesen …", "文字を読み取り中…", "글자를 읽는 중…", "Lendo o texto…"),
    "Reading the text… %lld of %lld pages": ("Leyendo el texto… %1$lld de %2$lld páginas", "Lecture du texte… %1$lld pages sur %2$lld", "Text wird gelesen … %1$lld von %2$lld Seiten", "文字を読み取り中… %1$lld/%2$lldページ", "글자를 읽는 중… %1$lld/%2$lld페이지", "Lendo o texto… %1$lld de %2$lld páginas"),
    "Recognition got stuck, restarting it. Just keep reading.": ("El reconocimiento se atascó; reiniciándolo. Sigue leyendo.", "La reconnaissance s’est bloquée, redémarrage. Continuez à lire.", "Die Erkennung hängt, sie wird neu gestartet. Lies einfach weiter.", "音声認識が止まったので再起動しています。そのまま読み続けてください。", "인식이 멈춰서 다시 시작하는 중이에요. 계속 읽으세요.", "O reconhecimento travou; reiniciando. Continue lendo."),
    "Recognize speech on this phone": ("Reconocer la voz en este teléfono", "Reconnaître la voix sur ce téléphone", "Sprache auf diesem Telefon erkennen", "この端末で音声を認識", "이 휴대폰에서 음성 인식", "Reconhecer a fala neste telefone"),
    "Remove": ("Quitar", "Retirer", "Entfernen", "削除", "삭제", "Remover"),
    "Remove this book from the shelf?": ("¿Quitar este libro de la estantería?", "Retirer ce livre de l’étagère ?", "Dieses Buch aus dem Regal entfernen?", "この本を本棚から削除しますか？", "이 책을 책장에서 삭제할까요?", "Remover este livro da estante?"),
    "Rename": ("Renombrar", "Renommer", "Umbenennen", "名前を変更", "이름 바꾸기", "Renomear"),
    "Rename book": ("Renombrar libro", "Renommer le livre", "Buch umbenennen", "本の名前を変更", "책 이름 바꾸기", "Renomear livro"),
    "Resume": ("Reanudar", "Reprendre", "Fortsetzen", "再開", "계속", "Retomar"),
    "Retake this page": ("Volver a fotografiar esta página", "Reprendre cette page", "Diese Seite neu fotografieren", "このページを撮り直す", "이 페이지 다시 찍기", "Fotografar esta página de novo"),
    "Save": ("Guardar", "Enregistrer", "Sichern", "保存", "저장", "Salvar"),
    "Sent": ("Se envía", "Envoyé", "Gesendet", "送られるもの", "보내는 것", "Enviado"),
    "Settings": ("Ajustes", "Réglages", "Einstellungen", "設定", "설정", "Ajustes"),
    "Shelf": ("Estantería", "Étagère", "Regal", "本棚", "책장", "Estante"),
    "Show the words it hears": ("Mostrar las palabras que oye", "Afficher les mots entendus", "Gehörte Wörter anzeigen", "聞き取った言葉を表示", "들은 말 보여 주기", "Mostrar as palavras que ouve"),
    "Skip": ("Omitir", "Passer", "Überspringen", "スキップ", "건너뛰기", "Pular"),
    "Small copies of the pages go to AI for analysis and aren't kept (Settings can turn this off).": (
        "Copias pequeñas de las páginas van a la IA para analizarlas y no se guardan (se puede desactivar en Ajustes).", "De petites copies des pages sont envoyées à l’IA pour analyse et ne sont pas conservées (désactivable dans Réglages).", "Kleine Kopien der Seiten gehen zur Analyse an eine KI und werden nicht gespeichert (in den Einstellungen abschaltbar).",
        "ページの縮小画像は AI に送って分析し、保存しません（設定でオフにできます）。", "페이지의 작은 사본은 AI로 보내 분석하고 저장하지 않아요(설정에서 끌 수 있어요).", "Cópias pequenas das páginas vão para a IA analisar e não são guardadas (dá para desativar em Ajustes)."),
    "Sound": ("Sonido", "Son", "Geräusch", "効果音", "효과음", "Som"),
    "Sound effect volume": ("Volumen de los efectos", "Volume des effets sonores", "Lautstärke der Geräusche", "効果音の音量", "효과음 음량", "Volume dos efeitos"),
    "Sounds": ("Sonidos", "Sons", "Geräusche", "効果音", "효과음", "Sons"),
    "Sounds guessed from the cover": ("Sonidos adivinados por la portada", "Sons devinés d’après la couverture", "Geräusche vom Cover geraten", "表紙から推測した効果音", "표지로 추측한 효과음", "Sons adivinhados pela capa"),
    "Start listening": ("Empezar a escuchar", "Commencer l’écoute", "Zuhören starten", "聞き取りを始める", "듣기 시작", "Começar a ouvir"),
    "Start my first story": ("Empezar mi primer cuento", "Commencer ma première histoire", "Meine erste Geschichte starten", "最初の物語を始める", "첫 이야기 시작하기", "Começar minha primeira história"),
    "Start reading": ("Empezar a leer", "Commencer la lecture", "Lesen starten", "読み始める", "읽기 시작", "Começar a ler"),
    "Start reading aloud": ("Empieza a leer en voz alta", "Commencez à lire à voix haute", "Fang an, laut vorzulesen", "声に出して読み始めましょう", "소리 내어 읽기 시작하세요", "Comece a ler em voz alta"),
    "Starting…": ("Iniciando…", "Démarrage…", "Wird gestartet …", "起動中…", "시작하는 중…", "Iniciando…"),
    "Step %lld of 3": ("Paso %lld de 3", "Étape %lld sur 3", "Schritt %lld von 3", "ステップ %lld/3", "3단계 중 %lld단계", "Passo %lld de 3"),
    "Stop": ("Terminar", "Arrêter", "Beenden", "終了", "끝내기", "Parar"),
    "Stop reading": ("Terminar la lectura", "Arrêter la lecture", "Lesen beenden", "読み聞かせを終える", "읽기 끝내기", "Parar a leitura"),
    "Swipe or tap the arrows to turn pages as you read.": ("Desliza o toca las flechas para pasar las páginas mientras lees.", "Balayez ou touchez les flèches pour tourner les pages en lisant.", "Wische oder tippe auf die Pfeile, um beim Lesen umzublättern.", "読みながら、スワイプか矢印でページをめくります。", "읽으면서 밀거나 화살표를 탭해 페이지를 넘기세요.", "Deslize ou toque nas setas para virar as páginas enquanto lê."),
    "Tap play to keep reading": ("Toca reproducir para seguir leyendo", "Touchez lecture pour continuer", "Tippe auf Wiedergabe, um weiterzulesen", "再生をタップして続ける", "재생을 탭해 계속 읽기", "Toque em reproduzir para continuar lendo"),
    "Tap when a sound is wrong, and it won't happen there again.": ("Toca cuando un sonido no encaje y no volverá a sonar ahí.", "Touchez quand un son est faux, il ne reviendra plus à cet endroit.", "Tippe, wenn ein Geräusch falsch ist, dann kommt es dort nicht wieder.", "音が違ったらタップ。次からそこでは鳴りません。", "소리가 틀리면 탭하세요. 다음에는 거기서 나지 않아요.", "Toque quando um som estiver errado e ele não tocará mais ali."),
    "That sound is wrong": ("Ese sonido no encaja", "Ce son est faux", "Dieses Geräusch ist falsch", "この音は違う", "이 소리는 틀려요", "Esse som está errado"),
    "That's PageChime.": ("Eso es PageChime.", "Voilà PageChime.", "Das ist PageChime.", "これが PageChime です。", "이게 PageChime이에요.", "Isso é o PageChime."),
    "That's how it knows where you are in the story. Your voice is never saved.": ("Así sabe por dónde vas en el cuento. Tu voz nunca se guarda.", "C’est ainsi qu’il sait où vous en êtes dans l’histoire. Votre voix n’est jamais enregistrée.", "So weiß es, wo du in der Geschichte bist. Deine Stimme wird nie gespeichert.", "これで物語のどこを読んでいるかが分かります。声は保存されません。", "그래야 이야기의 어디를 읽는지 알 수 있어요. 목소리는 저장되지 않아요.", "É assim que ele sabe onde você está na história. Sua voz nunca é salva."),
    "The %lld sounds you marked wrong won't play there next time.": ("Los %lld sonidos que marcaste como incorrectos no sonarán ahí la próxima vez.", "Les %lld sons marqués comme faux ne joueront plus à ces endroits la prochaine fois.", "Die %lld als falsch markierten Geräusche spielen dort nächstes Mal nicht.", "「違う」とした%lld個の音は、次回そこでは鳴りません。", "‘틀림’으로 표시한 소리 %lld개는 다음에 그곳에서 나지 않아요.", "Os %lld sons que você marcou como errados não tocarão ali na próxima vez."),
    "The app turns the pages with you. No need to touch the phone.": ("La app pasa las páginas contigo. No hace falta tocar el teléfono.", "L’app tourne les pages avec vous. Inutile de toucher le téléphone.", "Die App blättert mit dir um. Du musst das Telefon nicht berühren.", "アプリが一緒にページをめくります。スマホに触れる必要はありません。", "앱이 함께 페이지를 넘겨요. 휴대폰을 만지지 않아도 돼요.", "O app vira as páginas com você. Não precisa tocar no telefone."),
    "The cover and the barcode on the back": ("La portada y el código de barras de atrás", "La couverture et le code-barres au dos", "Das Cover und der Barcode auf der Rückseite", "表紙と裏表紙のバーコード", "표지와 뒤표지 바코드", "A capa e o código de barras atrás"),
    "The cover and the barcode on the back, in seconds. If another family shared this book, it's as good as every page.": ("La portada y el código de barras de atrás, en segundos. Si otra familia compartió este libro, es tan bueno como todas las páginas.", "La couverture et le code-barres au dos, en quelques secondes. Si une autre famille a partagé ce livre, c’est aussi bien que toutes les pages.", "Das Cover und der Barcode auf der Rückseite, in Sekunden. Hat eine andere Familie dieses Buch geteilt, ist es so gut wie jede Seite.", "表紙と裏表紙のバーコードを数秒で。ほかの家庭が共有済みなら、全ページと同じくらい良くなります。", "표지와 뒤표지 바코드를 몇 초 만에. 다른 가족이 이 책을 공유했다면 모든 페이지만큼 좋아요.", "A capa e o código de barras atrás, em segundos. Se outra família compartilhou este livro, fica tão bom quanto todas as páginas."),
    "The cover couldn't be worked out (no connection to the PageChime server, or no words on it). You can still read: sounds follow the words you say.": ("No se pudo interpretar la portada (sin conexión con el servidor de PageChime o sin palabras en ella). Aún puedes leer: los sonidos siguen las palabras que dices.", "Impossible d’analyser la couverture (pas de connexion au serveur PageChime, ou aucun mot dessus). Vous pouvez quand même lire : les sons suivent les mots que vous dites.", "Das Cover konnte nicht erkannt werden (keine Verbindung zum PageChime-Server oder keine Wörter darauf). Du kannst trotzdem lesen: Die Geräusche folgen deinen Wörtern.", "表紙を判別できませんでした（PageChime のサーバーにつながらないか、表紙に文字がありません）。そのまま読めます。音は読んだ言葉に合わせて鳴ります。", "표지를 알아보지 못했어요(PageChime 서버에 연결되지 않았거나 표지에 글자가 없어요). 그래도 읽을 수 있어요. 소리는 읽는 말에 따라 나요.", "Não foi possível entender a capa (sem conexão com o servidor do PageChime ou sem palavras nela). Você ainda pode ler: os sons seguem as palavras que você diz."),
    "The cover is quickest, every page works best. Books you photograph stay on your shelf.": ("La portada es lo más rápido; todas las páginas, lo que mejor funciona. Los libros que fotografías se quedan en tu estantería.", "La couverture est le plus rapide, toutes les pages le plus efficace. Les livres photographiés restent sur votre étagère.", "Das Cover geht am schnellsten, jede Seite wirkt am besten. Fotografierte Bücher bleiben in deinem Regal.", "表紙がいちばん速く、全ページがいちばん効果的。撮った本は本棚に残ります。", "표지가 가장 빠르고, 모든 페이지가 가장 좋아요. 찍은 책은 책장에 남아요.", "A capa é o mais rápido; todas as páginas, o que funciona melhor. Os livros fotografados ficam na sua estante."),
    "The cover's words and a small copy of it": ("Las palabras de la portada y una copia pequeña", "Les mots de la couverture et une petite copie", "Die Wörter des Covers und eine kleine Kopie davon", "表紙の文字と縮小画像", "표지 글자와 작은 사본", "As palavras da capa e uma cópia pequena"),
    "The cover, every page, the barcode on the back": ("La portada, cada página y el código de barras de atrás", "La couverture, chaque page, le code-barres au dos", "Das Cover, jede Seite, der Barcode auf der Rückseite", "表紙、全ページ、裏表紙のバーコード", "표지, 모든 페이지, 뒤표지 바코드", "A capa, cada página e o código de barras atrás"),
    "The end.": ("Fin.", "Fin.", "Ende.", "おしまい", "끝.", "Fim."),
    "The first pages are ready: you can start reading now.": ("Las primeras páginas están listas: ya puedes empezar a leer.", "Les premières pages sont prêtes : vous pouvez commencer à lire.", "Die ersten Seiten sind fertig: Du kannst jetzt anfangen zu lesen.", "最初のページの準備ができました。もう読み始められます。", "앞쪽 페이지가 준비됐어요. 지금 읽기 시작해도 돼요.", "As primeiras páginas estão prontas: você já pode começar a ler."),
    "The microphone is off for PageChime. Turn on Microphone and Speech Recognition in Settings to use it.": ("El micrófono está desactivado para PageChime. Activa Micrófono y Reconocimiento de voz en Ajustes para usarlo.", "Le micro est désactivé pour PageChime. Activez Micro et Reconnaissance vocale dans Réglages pour l’utiliser.", "Das Mikrofon ist für PageChime aus. Schalte Mikrofon und Spracherkennung in den Einstellungen ein.", "PageChime のマイクがオフです。設定で「マイク」と「音声認識」をオンにしてください。", "PageChime의 마이크가 꺼져 있어요. 설정에서 ‘마이크’와 ‘음성 인식’을 켜 주세요.", "O microfone está desativado para o PageChime. Ative Microfone e Reconhecimento de Fala em Ajustes."),
    "The photo couldn't be read. Retake this page.": ("No se pudo leer la foto. Vuelve a fotografiar esta página.", "Impossible de lire la photo. Reprenez cette page.", "Das Foto konnte nicht gelesen werden. Fotografiere die Seite neu.", "写真を読み取れませんでした。このページを撮り直してください。", "사진을 읽지 못했어요. 이 페이지를 다시 찍어 주세요.", "Não foi possível ler a foto. Fotografe esta página de novo."),
    "The sound service isn't answering. Keyword sounds still play; retrying.": ("El servicio de sonidos no responde. Las palabras clave siguen sonando; reintentando.", "Le service de sons ne répond pas. Les sons par mots-clés jouent toujours ; nouvel essai.", "Der Geräuschdienst antwortet nicht. Stichwort-Geräusche spielen weiter; neuer Versuch läuft.", "効果音サービスが応答しません。キーワードの音はそのまま鳴ります。再試行中です。", "효과음 서비스가 응답하지 않아요. 키워드 소리는 계속 나요. 다시 시도하는 중이에요.", "O serviço de sons não está respondendo. Os sons por palavra-chave continuam; tentando de novo."),
    "The sound service isn't answering. Photographed pages still play; retrying.": ("El servicio de sonidos no responde. Las páginas fotografiadas siguen sonando; reintentando.", "Le service de sons ne répond pas. Les pages photographiées jouent toujours ; nouvel essai.", "Der Geräuschdienst antwortet nicht. Fotografierte Seiten spielen weiter; neuer Versuch läuft.", "効果音サービスが応答しません。撮ったページの音はそのまま鳴ります。再試行中です。", "효과음 서비스가 응답하지 않아요. 찍은 페이지의 소리는 계속 나요. 다시 시도하는 중이에요.", "O serviço de sons não está respondendo. As páginas fotografadas continuam tocando; tentando de novo."),
    "The words heard while you read": ("Las palabras que se oyen mientras lees", "Les mots entendus pendant la lecture", "Die Wörter, die beim Lesen gehört werden", "読んでいる間に聞き取った言葉", "읽는 동안 들은 말", "As palavras ouvidas enquanto você lê"),
    "These sounds are a guess from the cover and title, and may be off. Photographing every page works much better.": ("Estos sonidos se adivinan por la portada y el título, y pueden fallar. Fotografiar todas las páginas funciona mucho mejor.", "Ces sons sont devinés d’après la couverture et le titre, et peuvent être à côté. Photographier toutes les pages marche bien mieux.", "Diese Geräusche sind vom Cover und Titel geraten und können danebenliegen. Jede Seite zu fotografieren wirkt viel besser.", "これらの音は表紙と書名からの推測なので、外れることがあります。全ページ撮るほうがずっと良くなります。", "이 소리들은 표지와 제목으로 추측한 거라 틀릴 수 있어요. 모든 페이지를 찍으면 훨씬 좋아요.", "Estes sons são um palpite pela capa e pelo título e podem errar. Fotografar todas as páginas funciona muito melhor."),
    "This page comes from a plan other families shared. Its words aren't on this phone, but PageChime still knows which words start each sound.": ("Esta página viene de un plan que compartieron otras familias. Sus palabras no están en este teléfono, pero PageChime sabe qué palabras activan cada sonido.", "Cette page vient d’un plan partagé par d’autres familles. Ses mots ne sont pas sur ce téléphone, mais PageChime sait quels mots déclenchent chaque son.", "Diese Seite stammt aus einem Plan, den andere Familien geteilt haben. Ihre Wörter sind nicht auf diesem Telefon, aber PageChime weiß, welche Wörter jedes Geräusch auslösen.", "このページはほかの家庭が共有したプランから来ています。文字はこの端末にありませんが、どの言葉でどの音が鳴るかは分かっています。", "이 페이지는 다른 가족이 공유한 계획에서 왔어요. 글자는 이 휴대폰에 없지만, 어떤 말에서 어떤 소리가 나는지는 알고 있어요.", "Esta página vem de um plano que outras famílias compartilharam. As palavras não estão neste telefone, mas o PageChime sabe quais palavras disparam cada som."),
    "This page's sounds are still getting ready…": ("Los sonidos de esta página aún se están preparando…", "Les sons de cette page se préparent encore…", "Die Geräusche dieser Seite werden noch vorbereitet …", "このページの効果音はまだ準備中です…", "이 페이지의 효과음을 아직 준비 중이에요…", "Os sons desta página ainda estão sendo preparados…"),
    "Three ways to read": ("Tres formas de leer", "Trois façons de lire", "Drei Arten zu lesen", "3つの読み方", "세 가지 읽기 방법", "Três formas de ler"),
    "Title": ("Título", "Titre", "Titel", "書名", "제목", "Título"),
    "To read it with sounds again you'd photograph it again.": ("Para volver a leerlo con sonidos tendrías que fotografiarlo otra vez.", "Pour le relire avec des sons, il faudra le photographier à nouveau.", "Um es wieder mit Geräuschen zu lesen, müsstest du es neu fotografieren.", "削除すると、音付きで読むにはもう一度撮る必要があります。", "삭제하면 소리와 함께 읽으려면 다시 찍어야 해요.", "Para lê-lo com sons de novo, você teria que fotografá-lo outra vez."),
    "Today's analysis on this phone is used up. Tap Try again tomorrow.": ("El análisis de hoy en este teléfono se agotó. Toca Reintentar mañana.", "L’analyse du jour sur ce téléphone est épuisée. Touchez Réessayer demain.", "Die heutige Analyse auf diesem Telefon ist aufgebraucht. Tippe morgen auf Erneut versuchen.", "この端末の今日の分析回数は使い切りました。明日「再試行」をタップしてください。", "이 휴대폰의 오늘 분석을 다 썼어요. 내일 ‘다시 시도’를 탭하세요.", "A análise de hoje neste telefone acabou. Toque em Tentar de novo amanhã."),
    "Today's live analysis on this phone is used up. Keyword sounds and photographed books still play; it's back tomorrow.": ("El análisis en vivo de hoy en este teléfono se agotó. Las palabras clave y los libros fotografiados siguen sonando; vuelve mañana.", "L’analyse en direct du jour sur ce téléphone est épuisée. Les sons par mots-clés et les livres photographiés jouent toujours ; retour demain.", "Die heutige Live-Analyse auf diesem Telefon ist aufgebraucht. Stichwort-Geräusche und fotografierte Bücher spielen weiter; morgen geht es wieder.", "この端末の今日のリアルタイム分析は使い切りました。キーワードの音と撮った本はそのまま鳴ります。明日戻ります。", "이 휴대폰의 오늘 실시간 분석을 다 썼어요. 키워드 소리와 찍은 책은 계속 나요. 내일 다시 돼요.", "A análise ao vivo de hoje neste telefone acabou. Os sons por palavra-chave e os livros fotografados continuam; volta amanhã."),
    "Today's live analysis on this phone is used up. Photographed books still play; it's back tomorrow.": ("El análisis en vivo de hoy en este teléfono se agotó. Los libros fotografiados siguen sonando; vuelve mañana.", "L’analyse en direct du jour sur ce téléphone est épuisée. Les livres photographiés jouent toujours ; retour demain.", "Die heutige Live-Analyse auf diesem Telefon ist aufgebraucht. Fotografierte Bücher spielen weiter; morgen geht es wieder.", "この端末の今日のリアルタイム分析は使い切りました。撮った本はそのまま鳴ります。明日戻ります。", "이 휴대폰의 오늘 실시간 분석을 다 썼어요. 찍은 책은 계속 나요. 내일 다시 돼요.", "A análise ao vivo de hoje neste telefone acabou. Os livros fotografados continuam; volta amanhã."),
    "Tonight's sounds": ("Los sonidos de esta noche", "Les sons de ce soir", "Die Geräusche von heute Abend", "今夜の音", "오늘 밤의 소리", "Os sons desta noite"),
    "Try again": ("Reintentar", "Réessayer", "Erneut versuchen", "再試行", "다시 시도", "Tentar de novo"),
    "Try it now": ("Pruébalo ahora", "Essayez maintenant", "Jetzt ausprobieren", "今すぐ試す", "지금 해 보기", "Experimente agora"),
    "Turn on the microphone": ("Activar el micrófono", "Activer le micro", "Mikrofon einschalten", "マイクをオンにする", "마이크 켜기", "Ativar o microfone"),
    "Turn your volume up so you can hear it": ("Sube el volumen para oírlo", "Montez le volume pour l’entendre", "Mach den Ton lauter, damit du es hörst", "音量を上げて聞こえるように", "들리도록 음량을 높이세요", "Aumente o volume para ouvir"),
    "Turned to page %lld": ("Pasó a la página %lld", "Passé à la page %lld", "Zu Seite %lld umgeblättert", "%lldページに進みました", "%lld페이지로 넘겼어요", "Virou para a página %lld"),
    "Use the pictures too": ("Usar también los dibujos", "Utiliser aussi les images", "Auch die Bilder nutzen", "絵も分析する", "그림도 분석하기", "Usar também as ilustrações"),
    "Volume": ("Volumen", "Volume", "Lautstärke", "音量", "음량", "Volume"),
    "Wait": ("Espera", "Attente", "Wartezeit", "待ち時間", "기다림", "Espera"),
    "Waiting": ("Esperando", "En attente", "Wartet", "待機中", "기다리는 중", "Aguardando"),
    "Waiting its turn": ("Esperando su turno", "En attente de son tour", "Wartet, bis es dran ist", "順番待ち", "차례를 기다리는 중", "Aguardando a vez"),
    "Want it better next time?": ("¿Quieres que salga mejor la próxima vez?", "Envie que ce soit mieux la prochaine fois ?", "Soll es nächstes Mal besser werden?", "次はもっと良くしたいですか？", "다음엔 더 좋게 하고 싶나요?", "Quer que fique melhor da próxima vez?"),
    "Which book tonight?": ("¿Qué libro esta noche?", "Quel livre ce soir ?", "Welches Buch heute Abend?", "今夜はどの本？", "오늘 밤엔 어떤 책?", "Qual livro hoje à noite?"),
    "While reading": ("Mientras lees", "Pendant la lecture", "Beim Lesen", "読み聞かせ中", "읽는 동안", "Durante a leitura"),
    "While you read, sounds follow the words you say, as when reading without scanning.": ("Mientras lees, los sonidos siguen las palabras que dices, como al leer sin fotografiar.", "Pendant la lecture, les sons suivent les mots que vous dites, comme en lisant sans photos.", "Beim Lesen folgen die Geräusche deinen Wörtern, wie beim Lesen ohne Fotos.", "読んでいる間は、撮らずに読むときと同じく、話した言葉に合わせて音が鳴ります。", "읽는 동안에는 찍지 않고 읽을 때처럼, 말하는 단어에 따라 소리가 나요.", "Enquanto você lê, os sons seguem as palavras que você diz, como ao ler sem fotografar."),
    "Within arm's reach is plenty. A normal reading voice is all it needs.": ("Al alcance de la mano basta. Solo necesita tu voz normal de lectura.", "À portée de main, c’est suffisant. Une voix de lecture normale suffit.", "In Reichweite genügt. Eine normale Lesestimme reicht.", "手の届く距離で十分。ふつうの声で読めば大丈夫です。", "손이 닿는 거리면 충분해요. 평소 목소리로 읽으면 돼요.", "Ao alcance da mão é suficiente. Basta sua voz normal de leitura."),
    "Without a book this lasts for this reading only. Photograph the cover and it's remembered.": ("Sin libro, esto solo vale para esta lectura. Fotografía la portada y se recordará.", "Sans livre, cela ne vaut que pour cette lecture. Photographiez la couverture et ce sera retenu.", "Ohne Buch gilt das nur für dieses Lesen. Fotografiere das Cover, dann wird es gemerkt.", "本を撮っていないので、今回の読み聞かせだけ有効です。表紙を撮れば覚えておけます。", "책을 찍지 않아서 이번 읽기에서만 적용돼요. 표지를 찍으면 기억해요.", "Sem livro, isto vale só para esta leitura. Fotografe a capa e fica guardado."),
    "Without photos": ("Sin fotos", "Sans photos", "Ohne Fotos", "撮らずに読む", "사진 없이", "Sem fotos"),
    "Wrong": ("No encaja", "Faux", "Falsch", "違う", "틀림", "Errado"),
    "You can find these again in Settings": ("Puedes volver a verlo en Ajustes", "Vous retrouverez ceci dans Réglages", "Du findest das wieder in den Einstellungen", "設定でもう一度見られます", "설정에서 다시 볼 수 있어요", "Você pode ver isto de novo em Ajustes"),
    "You can start now; later pages get ready while you read.": ("Ya puedes empezar; las páginas siguientes se preparan mientras lees.", "Vous pouvez commencer ; les pages suivantes se préparent pendant la lecture.", "Du kannst jetzt anfangen; spätere Seiten werden beim Lesen fertig.", "もう始められます。後のページは読んでいる間に準備されます。", "지금 시작해도 돼요. 뒤쪽 페이지는 읽는 동안 준비돼요.", "Você já pode começar; as próximas páginas ficam prontas enquanto lê."),
    "You read the story.\nThe sounds follow it.": ("Tú lees el cuento.\nLos sonidos lo siguen.", "Vous lisez l’histoire.\nLes sons la suivent.", "Du liest die Geschichte.\nDie Geräusche folgen ihr.", "あなたが物語を読み、\n音がそれについていきます。", "이야기는 당신이 읽고,\n소리는 그걸 따라가요.", "Você lê a história.\nOs sons acompanham."),
    "Your book": ("Tu libro", "Votre livre", "Dein Buch", "あなたの本", "내 책", "Seu livro"),
    "Your bookshelf": ("Tu estantería", "Votre étagère", "Dein Bücherregal", "本棚", "내 책장", "Sua estante"),
    "Your voice is never recorded. The words heard while reading, which sounds played and what you marked wrong are kept on this phone only, for up to 30 days, to make each book better here; they aren't uploaded. Page photos are read on this phone; a small copy is sent for analysis and not kept, unless you turn off “Use the pictures too”.": (
        "Tu voz nunca se graba. Las palabras oídas al leer, qué sonidos sonaron y lo que marcaste como incorrecto se guardan solo en este teléfono, hasta 30 días, para mejorar cada libro aquí; no se suben. Las fotos de las páginas se leen en este teléfono; una copia pequeña se envía para analizarla y no se guarda, salvo que desactives «Usar también los dibujos».",
        "Votre voix n’est jamais enregistrée. Les mots entendus pendant la lecture, les sons joués et ce que vous avez marqué comme faux restent sur ce téléphone uniquement, jusqu’à 30 jours, pour améliorer chaque livre ici ; rien n’est envoyé. Les photos des pages sont lues sur ce téléphone ; une petite copie est envoyée pour analyse et n’est pas conservée, sauf si vous désactivez « Utiliser aussi les images ».",
        "Deine Stimme wird nie aufgenommen. Die beim Lesen gehörten Wörter, welche Geräusche gespielt wurden und was du als falsch markiert hast, bleiben nur auf diesem Telefon, bis zu 30 Tage, um jedes Buch hier zu verbessern; sie werden nicht hochgeladen. Seitenfotos werden auf diesem Telefon gelesen; eine kleine Kopie wird zur Analyse geschickt und nicht gespeichert, außer du schaltest „Auch die Bilder nutzen“ aus.",
        "声は録音されません。読んでいる間に聞き取った言葉、鳴った音、「違う」とした箇所はこの端末にだけ最長30日保存され、この端末で本を良くするために使われます。アップロードはされません。ページの写真はこの端末で文字を読み取り、縮小版は分析のために送られますが保存されません（「絵も分析する」をオフにすると送りません）。",
        "목소리는 녹음되지 않아요. 읽는 동안 들은 말, 어떤 소리가 났는지, ‘틀림’으로 표시한 곳은 이 휴대폰에만 최대 30일 동안 저장되어 이 휴대폰에서 책을 더 좋게 만드는 데 쓰이고, 업로드되지 않아요. 페이지 사진은 이 휴대폰에서 글자를 읽고, 작은 사본은 분석을 위해 보내지만 저장하지 않아요(‘그림도 분석하기’를 끄면 보내지 않아요).",
        "Sua voz nunca é gravada. As palavras ouvidas durante a leitura, quais sons tocaram e o que você marcou como errado ficam só neste telefone, por até 30 dias, para melhorar cada livro aqui; nada é enviado. As fotos das páginas são lidas neste telefone; uma cópia pequena é enviada para análise e não é guardada, a menos que você desative “Usar também as ilustrações”."),
    "marked wrong": ("marcados como incorrectos", "marqués comme faux", "als falsch markiert", "「違う」", "‘틀림’", "marcados como errados"),
    "pages followed": ("páginas seguidas", "pages suivies", "Seiten gefolgt", "ページを自動で追従", "페이지 자동 넘김", "páginas acompanhadas"),
    "· background": ("· fondo", "· ambiance", "· Hintergrund", "· 背景音", "· 배경음", "· fundo"),
    "“%@” arrived a moment late. Saved, it plays right away next time.": ("«%@» llegó un poco tarde. Ya está guardado y la próxima vez sonará al momento.", "« %@ » est arrivé un peu tard. Il est enregistré et jouera tout de suite la prochaine fois.", "„%@“ kam einen Moment zu spät. Gespeichert, spielt es nächstes Mal sofort.", "「%@」は少し間に合いませんでした。保存したので次回はすぐ鳴ります。", "‘%@’이(가) 조금 늦게 도착했어요. 저장했으니 다음에는 바로 나요.", "“%@” chegou um pouco atrasado. Já está salvo e toca na hora da próxima vez."),
    "“%@” is wrong?": ("¿«%@» no encaja?", "« %@ » est faux ?", "„%@“ ist falsch?", "「%@」が違う？", "‘%@’이(가) 틀렸나요?", "“%@” está errado?"),
    "“%@”, which you marked wrong, won't play there next time.": ("«%@», que marcaste como incorrecto, no sonará ahí la próxima vez.", "« %@ », que vous avez marqué comme faux, ne jouera plus à cet endroit la prochaine fois.", "„%@“, das du als falsch markiert hast, spielt dort nächstes Mal nicht.", "「違う」とした「%@」は、次回そこでは鳴りません。", "‘틀림’으로 표시한 ‘%@’은(는) 다음에 그곳에서 나지 않아요.", "“%@”, que você marcou como errado, não tocará ali na próxima vez."),
}

STALE = [
    "%lld %@",
    "%lld %@ a look, see below. Tap a page to retake it.",
    "%lld %@ ready",
    "%lld %@ ready · %lld %@",
    "English, 简体中文, 繁體中文 or 粵語, switched at the top of the home screen.",
]



def unit(value, state):
    return {"stringUnit": {"state": state, "value": value}}


def localization(value, state):
    if isinstance(value, dict):
        return {"variations": {"plural": {form: unit(text, state) for form, text in value.items()}}}
    return unit(value, state)


def main():
    with open(CATALOG) as f:
        catalog = json.load(f)
    strings = catalog["strings"]
    # Keys whose plural words were English arguments, replaced by plural variations.
    for stale in STALE:
        strings.pop(stale, None)
    missing = []
    for key, extra in NEW.items():
        entry = strings.setdefault(key, {})
        if extra.get("manual"):
            entry["extractionState"] = "manual"
            entry.setdefault("comment", "Onboarding demo sound name; the key is computed (OnboardingView), so it was added by hand.")
        locs = entry.setdefault("localizations", {})
        for lang in ["en", "zh-Hans", "zh-Hant"]:
            if lang in extra and lang not in locs:
                locs[lang] = localization(extra[lang], "translated")
    for key, entry in strings.items():
        if key.startswith("NS"):
            continue
        values = T.get(key)
        if values is None:
            missing.append(key)
            continue
        locs = entry.setdefault("localizations", {})
        for lang, value in zip(LANGS, values):
            if lang not in locs:
                locs[lang] = localization(value, "needs_review")
    for key in T:
        if key not in strings:
            print(f"not in the catalog (skipped): {key!r}", file=sys.stderr)
    with open(CATALOG, "w") as f:
        json.dump(catalog, f, ensure_ascii=False, indent=2, separators=(",", " : "), sort_keys=True)
        f.write("\n")
    if missing:
        sys.exit("no translation for: " + ", ".join(repr(k) for k in missing))


if __name__ == "__main__":
    main()

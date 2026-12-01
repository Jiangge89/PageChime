#!/usr/bin/env python3
"""Machine translations, into the six stage K languages, of the UI strings
that `scripts/copy-to-catalog.py` moved out of `copy(English, 中文)` calls
(accounts, families, subscription, improvement, privacy). Before, these
showed English on phones set to those languages.

Merged into PageChime/Localizable.xcstrings as "needs_review", like
translations-stage-k.py. Never overwrites a translation already there.
Run from the repository root: python3 scripts/translations-copy.py

Where the English has a word argument (%@: "book"/"books") the
translations use the number alone (%1$lld), like the Chinese.
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "PageChime", "Localizable.xcstrings")
LANGS = ["es", "fr", "de", "ja", "ko", "pt"]

# key: (es, fr, de, ja, ko, pt)
T = {
    " ": (" ", " ", " ", "", " ", " "),
    " Your improvements are in the shared plans of %lld %@. Thank you!": (
        " Tus mejoras ya están en los planes compartidos de libros: %1$lld. ¡Gracias!",
        " Vos améliorations sont dans les plans partagés de livres : %1$lld. Merci !",
        " Deine Verbesserungen stecken in den geteilten Plänen von Büchern: %1$lld. Danke!",
        " あなたの改善は %1$lld 冊の共有プランに使われています。ありがとうございます！",
        " 내 개선이 책 %1$lld권의 공유 플랜에 쓰였어요. 고마워요!",
        " Suas melhorias estão nos planos compartilhados de livros: %1$lld. Obrigado!"),
    "%@ invited you. The family has %lld people.": (
        "%@ te ha invitado. La familia tiene %lld personas.",
        "%@ vous a invité. La famille compte %lld personnes.",
        "%@ hat dich eingeladen. Die Familie hat %lld Personen.",
        "%@ さんから招待されました。家族は %lld 人です。",
        "%@ 님이 초대했어요. 가족은 %lld명이에요.",
        "%@ convidou você. A família tem %lld pessoas."),
    "%lld %@ helped make this book better": (
        "Familias que mejoraron este libro: %1$lld",
        "Familles qui ont amélioré ce livre : %1$lld",
        "Familien, die dieses Buch verbessert haben: %1$lld",
        "%1$lld 家族がこの本をよくしました",
        "%1$lld가족이 이 책을 더 좋게 만들었어요",
        "Famílias que melhoraram este livro: %1$lld"),
    "%lld a month, then words only": (
        "%lld al mes; después, solo el texto",
        "%lld par mois, puis le texte seul",
        "%lld pro Monat, danach nur der Text",
        "月 %lld 冊、その後は文字だけ",
        "한 달에 %lld권, 그다음은 글자만",
        "%lld por mês; depois, só o texto"),
    "%lld invites not used yet": (
        "Invitaciones sin usar: %lld",
        "Invitations pas encore utilisées : %lld",
        "Noch nicht genutzte Einladungen: %lld",
        "まだ使われていない招待：%lld 件",
        "아직 안 쓴 초대 %lld개",
        "Convites ainda não usados: %lld"),
    "%lld of %lld books left": (
        "Quedan %1$lld de %2$lld libros",
        "Encore %1$lld livres sur %2$lld",
        "Noch %1$lld von %2$lld Büchern",
        "残り %1$lld 冊（%2$lld 冊中）",
        "%2$lld권 중 %1$lld권 남음",
        "Restam %1$lld de %2$lld livros"),
    "%lld of %lld free books left this month": (
        "Este mes quedan %1$lld de %2$lld libros gratis",
        "Ce mois-ci, encore %1$lld livres gratuits sur %2$lld",
        "Diesen Monat noch %1$lld von %2$lld kostenlosen Büchern",
        "今月の無料分は残り %1$lld 冊（%2$lld 冊中）",
        "이번 달 무료 %2$lld권 중 %1$lld권 남음",
        "Neste mês restam %1$lld de %2$lld livros grátis"),
    "%lld people": ("%lld personas", "%lld personnes", "%lld Personen", "%lld 人", "%lld명", "%lld pessoas"),
    "30 days": ("30 días", "30 jours", "30 Tage", "30日", "30일", "30 dias"),
    "7 days": ("7 días", "7 jours", "7 Tage", "7日", "7일", "7 dias"),
    "A book one of you photographs appears on everyone's phone, sounds and all, with each improvement. What each phone hears while reading stays on that phone.": (
        "Un libro que fotografía cualquiera aparece en los teléfonos de todos, con sus sonidos y cada mejora. Lo que oye cada teléfono al leer se queda en ese teléfono.",
        "Un livre photographié par l’un de vous apparaît sur le téléphone de chacun, avec ses sons et chaque amélioration. Ce que chaque téléphone entend pendant la lecture reste sur ce téléphone.",
        "Ein Buch, das einer von euch fotografiert, erscheint auf allen Telefonen, mit Geräuschen und jeder Verbesserung. Was ein Telefon beim Lesen hört, bleibt auf diesem Telefon.",
        "誰かが撮った本は、効果音や改善ごと全員の端末に表示されます。読み聞かせ中に聞き取った言葉は、それぞれの端末にだけ残ります。",
        "누군가 찍은 책은 소리와 개선 내용까지 모두의 휴대폰에 나타나요. 읽는 동안 들은 말은 각자의 휴대폰에만 남아요.",
        "Um livro que alguém fotografa aparece no telefone de todos, com os sons e cada melhoria. O que cada telefone ouve durante a leitura fica nesse telefone."),
    "A change goes into a book's shared plan once another family makes the same one, or when you marked that sound wrong yourself.": (
        "Un cambio entra en el plan compartido de un libro cuando otra familia hace el mismo, o cuando tú mismo marcaste ese sonido como incorrecto.",
        "Une modification entre dans le plan partagé d’un livre quand une autre famille fait la même, ou quand vous avez vous-même marqué ce son comme faux.",
        "Eine Änderung kommt in den geteilten Plan eines Buchs, sobald eine andere Familie dieselbe macht oder wenn du das Geräusch selbst als falsch markiert hast.",
        "ほかの家族も同じ変更をしたとき、またはあなた自身がその効果音を「違う」としたとき、変更が本の共有プランに入ります。",
        "다른 가족도 같은 변경을 했거나 직접 그 소리를 ‘틀림’으로 표시했을 때, 변경이 책의 공유 플랜에 들어가요.",
        "Uma mudança entra no plano compartilhado de um livro quando outra família faz a mesma, ou quando você mesmo marcou aquele som como errado."),
    "A family comes with PageChime Plus. Once you subscribe, everyone in it has Plus too.": (
        "La familia forma parte de PageChime Plus. Cuando te suscribes, todos en ella tienen Plus.",
        "La famille fait partie de PageChime Plus. Une fois abonné, tout le monde dans la famille a Plus.",
        "Eine Familie gehört zu PageChime Plus. Sobald du abonnierst, haben alle in der Familie Plus.",
        "家族は PageChime Plus の機能です。登録すると、家族全員が Plus を使えます。",
        "가족은 PageChime Plus에 포함돼요. 구독하면 가족 모두가 Plus를 쓸 수 있어요.",
        "A família faz parte do PageChime Plus. Quando você assina, todos nela têm Plus."),
    "A family needs Sign in with Apple, for you and for whoever you invite.": (
        "Para una familia hace falta iniciar sesión con Apple, tú y quien invites.",
        "Une famille nécessite « Se connecter avec Apple », pour vous et pour les personnes invitées.",
        "Für eine Familie braucht es „Mit Apple anmelden“, für dich und alle, die du einlädst.",
        "家族を使うには、あなたも招待する人も Apple でサインインする必要があります。",
        "가족을 만들거나 참여하려면 나와 초대받는 사람 모두 Apple로 로그인해야 해요.",
        "Uma família precisa de “Iniciar sessão com a Apple”, para você e para quem você convidar."),
    "A few seconds; sounds guessed from the cover.": (
        "Unos segundos; sonidos deducidos de la portada.",
        "Quelques secondes ; sons devinés d’après la couverture.",
        "Ein paar Sekunden; Geräusche anhand des Covers geschätzt.",
        "数秒。効果音は表紙から推測します。",
        "몇 초면 돼요. 소리는 표지로 추측해요.",
        "Alguns segundos; sons deduzidos pela capa."),
    "A sound for every line it reads; sounds only drawn in the pictures are missed.": (
        "Un sonido para cada frase que lee; se pierden los sonidos que solo están en los dibujos.",
        "Un son pour chaque phrase lue ; les sons seulement dessinés dans les images sont manqués.",
        "Ein Geräusch zu jedem gelesenen Satz; Geräusche, die nur in den Bildern stecken, fehlen.",
        "読んだ文ごとに効果音。絵にだけ描かれた音は鳴りません。",
        "읽는 문장마다 소리가 나요. 그림에만 있는 소리는 빠져요.",
        "Um som para cada frase lida; sons que só aparecem nas ilustrações ficam de fora."),
    "Account": ("Cuenta", "Compte", "Konto", "アカウント", "계정", "Conta"),
    "Being improved from your last readings: ready next time you open it.": (
        "Mejorándose con tus últimas lecturas: estará listo la próxima vez que lo abras.",
        "En cours d’amélioration d’après vos dernières lectures : prêt la prochaine fois que vous l’ouvrirez.",
        "Wird anhand deiner letzten Lesungen verbessert: beim nächsten Öffnen bereit.",
        "最近の読み聞かせをもとに改善中。次に開くときに使えます。",
        "최근 읽기를 바탕으로 개선 중이에요. 다음에 열 때 쓸 수 있어요.",
        "Sendo melhorado com suas últimas leituras: pronto na próxima vez que você abrir."),
    "Better after each reading": (
        "Mejor tras cada lectura", "Meilleur après chaque lecture", "Besser nach jeder Lesung",
        "読むたびに改善", "읽을 때마다 개선", "Melhor depois de cada leitura"),
    "Books and bookshelf": ("Libros y estantería", "Livres et bibliothèque", "Bücher und Bücherregal", "本と本棚", "책과 책장", "Livros e estante"),
    "Books another family shared": (
        "Libros que compartió otra familia", "Livres partagés par une autre famille", "Bücher, die eine andere Familie geteilt hat",
        "ほかの家族が共有した本", "다른 가족이 공유한 책", "Livros que outra família compartilhou"),
    "Books waiting to be improved won't be. Improved sound plans stay: they have no words in them.": (
        "Los libros que esperaban mejora ya no se mejorarán. Los planes de sonido mejorados se quedan: no contienen texto.",
        "Les livres en attente d’amélioration ne seront pas améliorés. Les plans sonores améliorés restent : ils ne contiennent aucun texte.",
        "Bücher, die auf eine Verbesserung warten, werden nicht mehr verbessert. Verbesserte Geräuschpläne bleiben: Sie enthalten keinen Text.",
        "改善待ちの本は改善されなくなります。改善済みの効果音プランは残ります（文字は含まれません）。",
        "개선을 기다리던 책은 개선되지 않아요. 개선된 소리 플랜은 남아요. 글자는 들어 있지 않아요.",
        "Os livros esperando melhoria não serão melhorados. Os planos de som melhorados ficam: eles não têm texto."),
    "Bookshelf": ("Estantería", "Bibliothèque", "Bücherregal", "本棚", "책장", "Estante"),
    "Can't reach PageChime. Check the internet connection.": (
        "No se puede conectar con PageChime. Revisa la conexión a internet.",
        "Impossible de joindre PageChime. Vérifiez la connexion Internet.",
        "PageChime ist nicht erreichbar. Prüfe die Internetverbindung.",
        "PageChime に接続できません。インターネット接続を確認してください。",
        "PageChime에 연결할 수 없어요. 인터넷 연결을 확인하세요.",
        "Não foi possível conectar ao PageChime. Verifique a conexão com a internet."),
    "Cancel them": ("Anularlas", "Les annuler", "Alle widerrufen", "すべて取り消す", "모두 취소", "Cancelar todos"),
    "Change phones or reinstall without losing a book.": (
        "Cambia de teléfono o reinstala sin perder ningún libro.",
        "Changez de téléphone ou réinstallez sans perdre un livre.",
        "Wechsle das Telefon oder installiere neu, ohne ein Buch zu verlieren.",
        "機種変更や再インストールでも本はなくなりません。",
        "휴대폰을 바꾸거나 다시 설치해도 책이 사라지지 않아요.",
        "Troque de telefone ou reinstale sem perder nenhum livro."),
    "Couldn't delete the account. Check the internet connection and try again.": (
        "No se pudo eliminar la cuenta. Revisa la conexión a internet e inténtalo de nuevo.",
        "Impossible de supprimer le compte. Vérifiez la connexion Internet et réessayez.",
        "Das Konto konnte nicht gelöscht werden. Prüfe die Internetverbindung und versuch es noch einmal.",
        "アカウントを削除できませんでした。インターネット接続を確認して、もう一度お試しください。",
        "계정을 삭제하지 못했어요. 인터넷 연결을 확인하고 다시 시도하세요.",
        "Não foi possível apagar a conta. Verifique a conexão com a internet e tente de novo."),
    "Couldn't reach the server. Try again later.": (
        "No se pudo conectar con el servidor. Inténtalo más tarde.",
        "Impossible de joindre le serveur. Réessayez plus tard.",
        "Der Server war nicht erreichbar. Versuch es später noch einmal.",
        "サーバーに接続できませんでした。しばらくしてからお試しください。",
        "서버에 연결할 수 없어요. 잠시 후 다시 시도하세요.",
        "Não foi possível conectar ao servidor. Tente mais tarde."),
    "Create a family": ("Crear una familia", "Créer une famille", "Familie gründen", "家族を作成", "가족 만들기", "Criar uma família"),
    "Create a family and share one bookshelf with the people you read with.": (
        "Crea una familia y comparte una estantería con quienes leen contigo.",
        "Créez une famille et partagez une bibliothèque avec ceux qui lisent avec vous.",
        "Gründe eine Familie und teile ein Bücherregal mit denen, die mit dir vorlesen.",
        "家族を作って、一緒に読む人と本棚を共有しましょう。",
        "가족을 만들어 함께 읽는 사람들과 책장 하나를 같이 써요.",
        "Crie uma família e compartilhe uma estante com quem lê com você."),
    "Create one: up to 6 people, all with Plus": (
        "Crear una: hasta 6 personas, todas con Plus",
        "En créer une : jusqu’à 6 personnes, toutes avec Plus",
        "Eine gründen: bis zu 6 Personen, alle mit Plus",
        "作成できる：最大6人、全員が Plus",
        "만들기 가능: 최대 6명, 모두 Plus",
        "Criar uma: até 6 pessoas, todas com Plus"),
    "Created the family": ("Creó la familia", "A créé la famille", "Hat die Familie gegründet", "家族の作成者", "가족을 만든 사람", "Criou a família"),
    "Creating a family comes with PageChime Plus, and then everyone you invite has Plus too. Joining one is free. The books on this phone go on the family's shelf, for everyone in it to see.": (
        "Crear una familia forma parte de PageChime Plus, y así todos los que invites también tienen Plus. Unirse a una es gratis. Los libros de este teléfono pasan a la estantería de la familia, para que todos los vean.",
        "Créer une famille fait partie de PageChime Plus, et chaque personne invitée a alors Plus aussi. En rejoindre une est gratuit. Les livres de ce téléphone vont dans la bibliothèque de la famille, visibles par tous.",
        "Eine Familie zu gründen gehört zu PageChime Plus, und dann haben alle, die du einlädst, auch Plus. Einer beizutreten ist kostenlos. Die Bücher auf diesem Telefon kommen ins Familienregal, für alle sichtbar.",
        "家族の作成は PageChime Plus の機能で、招待した人も全員 Plus を使えます。家族への参加は無料です。この端末の本は家族の本棚に入り、全員が見られます。",
        "가족 만들기는 PageChime Plus에 포함되고, 초대한 사람도 모두 Plus를 쓸 수 있어요. 가족에 참여하는 건 무료예요. 이 휴대폰의 책은 가족 책장에 들어가 모두가 볼 수 있어요.",
        "Criar uma família faz parte do PageChime Plus, e todos que você convidar também têm Plus. Entrar em uma é grátis. Os livros deste telefone vão para a estante da família, para todos verem."),
    "Delete account": ("Eliminar cuenta", "Supprimer le compte", "Konto löschen", "アカウントを削除", "계정 삭제", "Apagar conta"),
    "Delete uploaded readings": (
        "Eliminar las lecturas subidas", "Supprimer les lectures envoyées", "Hochgeladene Lesungen löschen",
        "アップロードした読み聞かせを削除", "업로드한 읽기 기록 삭제", "Apagar as leituras enviadas"),
    "Delete uploaded readings?": (
        "¿Eliminar las lecturas subidas?", "Supprimer les lectures envoyées ?", "Hochgeladene Lesungen löschen?",
        "アップロードした読み聞かせを削除しますか？", "업로드한 읽기 기록을 삭제할까요?", "Apagar as leituras enviadas?"),
    "Delete your account?": ("¿Eliminar tu cuenta?", "Supprimer votre compte ?", "Dein Konto löschen?", "アカウントを削除しますか？", "계정을 삭제할까요?", "Apagar sua conta?"),
    "Deleted from the server": ("Se elimina del servidor", "Supprimé du serveur", "Wird vom Server gelöscht", "サーバーから削除", "서버에서 삭제돼요", "Apagado do servidor"),
    "Deleted from the server as soon as the book is improved, usually within a day; if it hasn't been by then, after this long. The improved sound plan has no words in it and stays.": (
        "Se elimina del servidor en cuanto el libro se mejora, normalmente en un día; si para entonces no se ha mejorado, tras este plazo. El plan de sonido mejorado no contiene texto y se queda.",
        "Supprimé du serveur dès que le livre est amélioré, en général sous un jour ; sinon, après ce délai. Le plan sonore amélioré ne contient aucun texte et reste.",
        "Wird vom Server gelöscht, sobald das Buch verbessert ist, meist innerhalb eines Tages; sonst nach dieser Zeit. Der verbesserte Geräuschplan enthält keinen Text und bleibt.",
        "本の改善が終わるとすぐ（通常1日以内）サーバーから削除されます。それまでに改善されなかった場合も、この期間で削除されます。改善後の効果音プランには文字が含まれず、残ります。",
        "책이 개선되면 바로(보통 하루 안에) 서버에서 삭제돼요. 그때까지 개선되지 않으면 이 기간 뒤에 삭제돼요. 개선된 소리 플랜에는 글자가 없고 남아요.",
        "Apagado do servidor assim que o livro é melhorado, geralmente em um dia; se não for até lá, depois deste prazo. O plano de som melhorado não tem texto e fica."),
    "Deleted from the server.": ("Eliminado del servidor.", "Supprimé du serveur.", "Vom Server gelöscht.", "サーバーから削除しました。", "서버에서 삭제했어요.", "Apagado do servidor."),
    "Each book on your shelf: its title, ISBN, the words of each page, its sound plan, a small cover picture and the sounds you marked wrong. Only you, and your family if you make one, can see them, and they're deleted with the book or the account. The words heard while reading stay on this phone, unless you turn on “Improve books after reading”; then they're deleted from the server once the book is improved.": (
        "Cada libro de tu estantería: título, ISBN, el texto de cada página, su plan de sonido, una portada pequeña y los sonidos que marcaste como incorrectos. Solo tú (y tu familia, si creas una) puede verlos, y se eliminan con el libro o la cuenta. Las palabras oídas al leer se quedan en este teléfono, salvo que actives «Mejorar los libros tras leer»; entonces se eliminan del servidor cuando el libro se mejora.",
        "Chaque livre de votre bibliothèque : titre, ISBN, texte de chaque page, plan sonore, petite image de couverture et sons marqués comme faux. Seuls vous (et votre famille, si vous en créez une) pouvez les voir, et ils sont supprimés avec le livre ou le compte. Les mots entendus pendant la lecture restent sur ce téléphone, sauf si vous activez « Améliorer les livres après la lecture » ; ils sont alors supprimés du serveur une fois le livre amélioré.",
        "Jedes Buch in deinem Regal: Titel, ISBN, der Text jeder Seite, sein Geräuschplan, ein kleines Coverbild und die Geräusche, die du als falsch markiert hast. Nur du (und deine Familie, falls du eine gründest) siehst sie, und sie werden mit dem Buch oder dem Konto gelöscht. Die beim Lesen gehörten Wörter bleiben auf diesem Telefon, außer du schaltest „Bücher nach dem Lesen verbessern“ ein; dann werden sie vom Server gelöscht, sobald das Buch verbessert ist.",
        "本棚の各本：タイトル、ISBN、各ページの文字、効果音プラン、小さな表紙画像、「違う」とした効果音。見られるのはあなた（家族を作った場合は家族も）だけで、本やアカウントを削除すると一緒に削除されます。読み聞かせ中に聞き取った言葉はこの端末に残ります。「読んだあとに本を改善」をオンにした場合は、本の改善が終わるとサーバーから削除されます。",
        "책장의 각 책: 제목, ISBN, 페이지마다의 글, 소리 플랜, 작은 표지 이미지, ‘틀림’으로 표시한 소리. 나(가족을 만들었다면 가족도)만 볼 수 있고, 책이나 계정을 지우면 함께 삭제돼요. 읽는 동안 들은 말은 이 휴대폰에 남아요. ‘읽은 뒤 책 개선’을 켜면 책이 개선된 뒤 서버에서 삭제돼요.",
        "Cada livro da sua estante: título, ISBN, o texto de cada página, o plano de som, uma capa pequena e os sons que você marcou como errados. Só você (e sua família, se criar uma) pode vê-los, e eles são apagados com o livro ou a conta. As palavras ouvidas durante a leitura ficam neste telefone, a menos que você ative “Melhorar os livros depois da leitura”; nesse caso, são apagadas do servidor quando o livro é melhorado."),
    "Each invite works once, within 7 days. Send it by Messages; they sign in with Apple to join.": (
        "Cada invitación sirve una vez, durante 7 días. Envíala por Mensajes; para unirse, inician sesión con Apple.",
        "Chaque invitation sert une fois, sous 7 jours. Envoyez-la par Messages ; pour rejoindre, la personne se connecte avec Apple.",
        "Jede Einladung gilt einmal, 7 Tage lang. Schick sie per Nachrichten; zum Beitreten melden sie sich mit Apple an.",
        "招待は1回だけ、7日以内に使えます。メッセージで送ってください。相手は Apple でサインインして参加します。",
        "초대는 7일 안에 한 번만 쓸 수 있어요. 메시지로 보내면 상대가 Apple로 로그인해 참여해요.",
        "Cada convite vale uma vez, em até 7 dias. Envie pelo Mensagens; a pessoa inicia sessão com a Apple para entrar."),
    "Enter invite code": ("Introducir código de invitación", "Saisir un code d’invitation", "Einladungscode eingeben", "招待コードを入力", "초대 코드 입력", "Digitar código de convite"),
    "Every book on your cloud shelf: the words of its pages, its sound plan, its cover picture and what you marked wrong": (
        "Cada libro de tu estantería en la nube: el texto de sus páginas, su plan de sonido, su portada y lo que marcaste como incorrecto",
        "Chaque livre de votre bibliothèque en ligne : le texte de ses pages, son plan sonore, sa couverture et ce que vous avez marqué comme faux",
        "Jedes Buch in deinem Cloud-Regal: der Text seiner Seiten, sein Geräuschplan, sein Coverbild und was du als falsch markiert hast",
        "クラウドの本棚の各本：ページの文字、効果音プラン、表紙画像、「違う」とした箇所",
        "클라우드 책장의 각 책: 페이지의 글, 소리 플랜, 표지 이미지, ‘틀림’으로 표시한 곳",
        "Cada livro da sua estante na nuvem: o texto das páginas, o plano de som, a capa e o que você marcou como errado"),
    "Every book, every reading, at its best.": (
        "Cada libro y cada lectura, en su mejor versión.", "Chaque livre, chaque lecture, au meilleur.", "Jedes Buch, jede Lesung, so gut wie möglich.",
        "どの本も、どの読み聞かせも、いちばんいい状態で。", "모든 책, 모든 읽기를 가장 좋게.", "Cada livro, cada leitura, no seu melhor."),
    "Every iPhone and iPad signed in with your Apple ID shares the same bookshelf.": (
        "Todos los iPhone y iPad con tu cuenta de Apple comparten la misma estantería.",
        "Chaque iPhone et iPad connecté avec votre identifiant Apple partage la même bibliothèque.",
        "Alle iPhones und iPads mit deiner Apple-ID teilen dasselbe Bücherregal.",
        "同じ Apple アカウントでサインインした iPhone と iPad は、同じ本棚を共有します。",
        "같은 Apple 계정으로 로그인한 iPhone과 iPad는 같은 책장을 함께 써요.",
        "Todos os iPhones e iPads com seu ID Apple compartilham a mesma estante."),
    "Every page, words only": ("Todas las páginas, solo el texto", "Toutes les pages, texte seul", "Alle Seiten, nur Text", "全ページ、文字だけ", "모든 페이지, 글자만", "Todas as páginas, só o texto"),
    "Family": ("Familia", "Famille", "Familie", "家族", "가족", "Família"),
    "Family bookshelf": ("Estantería familiar", "Bibliothèque familiale", "Familienregal", "家族の本棚", "가족 책장", "Estante da família"),
    "Family member %lld": ("Familiar %lld", "Membre de la famille %lld", "Familienmitglied %lld", "家族 %lld", "가족 %lld", "Familiar %lld"),
    "For books with a photographed barcode: only which sounds go where, with the words as unreadable hashes. Never the text, what was heard, or photos.": (
        "Para libros con el código de barras fotografiado: solo qué sonido va en cada sitio, con las palabras como hashes ilegibles. Nunca el texto, lo que se oyó ni las fotos.",
        "Pour les livres dont le code-barres a été photographié : seulement quels sons vont où, avec les mots en empreintes illisibles. Jamais le texte, ce qui a été entendu ni les photos.",
        "Für Bücher mit fotografiertem Barcode: nur welches Geräusch wohin gehört, die Wörter als unlesbare Hashes. Nie der Text, das Gehörte oder Fotos.",
        "バーコードを撮った本だけ：どこにどの効果音か、言葉は読めないハッシュで。文字、聞き取った言葉、写真は共有しません。",
        "바코드를 찍은 책만: 어디에 어떤 소리인지, 단어는 읽을 수 없는 해시로. 글, 들은 말, 사진은 공유하지 않아요.",
        "Para livros com o código de barras fotografado: só qual som vai em cada lugar, com as palavras como hashes ilegíveis. Nunca o texto, o que foi ouvido ou fotos."),
    "Free": ("Gratis", "Gratuit", "Kostenlos", "無料", "무료", "Grátis"),
    "Free plan": ("Plan gratuito", "Formule gratuite", "Kostenloser Plan", "無料プラン", "무료 플랜", "Plano grátis"),
    "Free trial": ("Prueba gratuita", "Essai gratuit", "Kostenloser Test", "無料トライアル中", "무료 체험 중", "Teste grátis"),
    "Free: improvements you share aren't limited. Without sharing (or for a book without a barcode), each book is improved up to %lld times a month, %lld in all. You can change all of this in Settings.": (
        "Gratis: las mejoras que compartes no tienen límite. Sin compartir (o en un libro sin código de barras), cada libro se mejora hasta %lld veces al mes, %lld en total. Puedes cambiar todo esto en Ajustes.",
        "Gratuit : les améliorations partagées sont illimitées. Sans partage (ou pour un livre sans code-barres), chaque livre est amélioré jusqu’à %lld fois par mois, %lld au total. Vous pouvez tout changer dans Réglages.",
        "Kostenlos: geteilte Verbesserungen sind unbegrenzt. Ohne Teilen (oder bei einem Buch ohne Barcode) wird jedes Buch bis zu %lld-mal im Monat verbessert, %lld insgesamt. Du kannst das alles in den Einstellungen ändern.",
        "無料：共有する改善は無制限。共有しない場合（またはバーコードのない本）は、1冊につき月 %lld 回まで、全体で月 %lld 回まで改善します。設定でいつでも変更できます。",
        "무료: 공유하는 개선은 제한이 없어요. 공유하지 않으면(또는 바코드가 없는 책은) 책마다 한 달에 %lld번, 전체 %lld번까지 개선해요. 모두 설정에서 바꿀 수 있어요.",
        "Grátis: as melhorias que você compartilha não têm limite. Sem compartilhar (ou num livro sem código de barras), cada livro é melhorado até %lld vezes por mês, %lld no total. Você pode mudar tudo isso em Ajustes."),
    "Free: reading is never limited. Each month %lld new books are analyzed with their pictures (then words only), and reading without photos has live analysis %lld times a day. Plus has no limits.": (
        "Gratis: leer nunca tiene límite. Cada mes se analizan %lld libros nuevos con sus dibujos (después, solo el texto), y leer sin fotos tiene análisis en directo %lld veces al día. Plus no tiene límites.",
        "Gratuit : la lecture n’est jamais limitée. Chaque mois, %lld nouveaux livres sont analysés avec leurs images (puis le texte seul), et la lecture sans photo a une analyse en direct %lld fois par jour. Plus n’a aucune limite.",
        "Kostenlos: Lesen ist nie begrenzt. Jeden Monat werden %lld neue Bücher mit ihren Bildern analysiert (danach nur der Text), und Lesen ohne Fotos hat %lld-mal am Tag Live-Analyse. Plus hat keine Grenzen.",
        "無料：読むことは無制限。毎月 %lld 冊の新しい本を絵ごと分析し（その後は文字だけ）、写真なしで読むときのリアルタイム分析は1日 %lld 回まで。Plus は無制限です。",
        "무료: 읽기는 제한이 없어요. 매달 새 책 %lld권은 그림까지 분석하고(그다음은 글자만), 사진 없이 읽을 때 실시간 분석은 하루 %lld번이에요. Plus는 제한이 없어요.",
        "Grátis: ler nunca tem limite. Todo mês, %lld livros novos são analisados com as ilustrações (depois, só o texto), e ler sem fotos tem análise ao vivo %lld vezes por dia. O Plus não tem limites."),
    "Full sounds": ("Sonidos completos", "Tous les sons", "Alle Geräusche", "効果音すべて", "모든 소리", "Sons completos"),
    "Hide my name": ("Ocultar mi nombre", "Masquer mon nom", "Meinen Namen ausblenden", "名前を表示しない", "내 이름 숨기기", "Ocultar meu nome"),
    "Improve books after reading": (
        "Mejorar los libros tras leer", "Améliorer les livres après la lecture", "Bücher nach dem Lesen verbessern",
        "読んだあとに本を改善", "읽은 뒤 책 개선", "Melhorar os livros depois da leitura"),
    "Improving this book is on: if tonight's reading needs it, it's sent when you leave.": (
        "La mejora de este libro está activada: si la lectura de hoy lo necesita, se envía al salir.",
        "L’amélioration de ce livre est activée : si la lecture de ce soir en a besoin, elle est envoyée quand vous quittez.",
        "Verbessern ist an: Wenn die heutige Lesung es braucht, wird sie beim Verlassen gesendet.",
        "本の改善はオンです。今回の読み聞かせで必要なら、この画面を離れるときに送信します。",
        "이 책 개선이 켜져 있어요. 이번 읽기에 필요하면 이 화면을 나갈 때 보내요.",
        "A melhoria deste livro está ativada: se a leitura de hoje precisar, ela é enviada quando você sair."),
    "Invite code": ("Código de invitación", "Code d’invitation", "Einladungscode", "招待コード", "초대 코드", "Código de convite"),
    "Invite code, e.g. K7MX-4QPA": (
        "Código de invitación, p. ej. K7MX-4QPA", "Code d’invitation, p. ex. K7MX-4QPA", "Einladungscode, z. B. K7MX-4QPA",
        "招待コード（例：K7MX-4QPA）", "초대 코드(예: K7MX-4QPA)", "Código de convite, ex.: K7MX-4QPA"),
    "Invite someone": ("Invitar a alguien", "Inviter quelqu’un", "Jemanden einladen", "家族を招待", "가족 초대", "Convidar alguém"),
    "Join": ("Unirse", "Rejoindre", "Beitreten", "参加", "참여", "Entrar"),
    "Join a family": ("Unirse a una familia", "Rejoindre une famille", "Einer Familie beitreten", "家族に参加", "가족에 참여", "Entrar em uma família"),
    "Join one": ("Unirse a una", "En rejoindre une", "Einer beitreten", "参加できる", "참여 가능", "Entrar em uma"),
    "Joining a family needs Sign in with Apple.": (
        "Para unirte a una familia, inicia sesión con Apple.",
        "Pour rejoindre une famille, connectez-vous avec Apple.",
        "Um einer Familie beizutreten, melde dich mit Apple an.",
        "家族に参加するには Apple でサインインしてください。",
        "가족에 참여하려면 Apple로 로그인해야 해요.",
        "Para entrar em uma família, inicie sessão com a Apple."),
    "Keep for": ("Conservar durante", "Conserver pendant", "Aufbewahren für", "保存期間", "보관 기간", "Guardar por"),
    "Keep the uploaded words at most": (
        "Conservar el texto subido como máximo", "Conserver le texte envoyé au maximum", "Hochgeladenen Text höchstens aufbewahren",
        "アップロードした文字の最長保存期間", "업로드한 글자 최대 보관 기간", "Guardar o texto enviado no máximo"),
    "Keep uploaded words at most": (
        "Conservar el texto subido como máximo", "Conserver le texte envoyé au maximum", "Hochgeladenen Text höchstens aufbewahren",
        "アップロードした文字の保存期間", "업로드한 글자 보관 기간", "Guardar o texto enviado no máximo"),
    "Keep your bookshelf": ("Conserva tu estantería", "Gardez votre bibliothèque", "Behalte dein Bücherregal", "本棚を保存", "책장 보관하기", "Guarde sua estante"),
    "Leave": ("Salir", "Quitter", "Verlassen", "退出", "나가기", "Sair"),
    "Leave the family": ("Salir de la familia", "Quitter la famille", "Familie verlassen", "家族から退出", "가족에서 나가기", "Sair da família"),
    "Leave the family?": ("¿Salir de la familia?", "Quitter la famille ?", "Familie verlassen?", "家族から退出しますか？", "가족에서 나갈까요?", "Sair da família?"),
    "Let's share our PageChime bookshelf. Open %@ or enter the code %@ in PageChime → Settings → Family (works once, within 7 days).": (
        "Compartamos nuestra estantería de PageChime. Abre %@ o introduce el código %@ en PageChime → Ajustes → Familia (sirve una vez, durante 7 días).",
        "Partageons notre bibliothèque PageChime. Ouvrez %@ ou saisissez le code %@ dans PageChime → Réglages → Famille (valable une fois, sous 7 jours).",
        "Lass uns unser PageChime-Bücherregal teilen. Öffne %@ oder gib den Code %@ in PageChime → Einstellungen → Familie ein (gilt einmal, 7 Tage lang).",
        "PageChime の本棚を一緒に使いましょう。%@ を開くか、PageChime → 設定 → 家族 でコード %@ を入力してください（1回限り、7日以内）。",
        "PageChime 책장을 같이 써요. %@ 을(를) 열거나 PageChime → 설정 → 가족에서 코드 %@ 을(를) 입력하세요(7일 안에 한 번만 쓸 수 있어요).",
        "Vamos compartilhar nossa estante do PageChime. Abra %@ ou digite o código %@ em PageChime → Ajustes → Família (vale uma vez, em até 7 dias)."),
    "Live analysis for %lld readings a day, then keywords": (
        "Análisis en directo en %lld lecturas al día; después, palabras clave",
        "Analyse en direct pour %lld lectures par jour, puis mots-clés",
        "Live-Analyse für %lld Lesungen am Tag, danach Stichwörter",
        "1日 %lld 回までリアルタイム分析、その後はキーワードのみ",
        "하루 %lld번 실시간 분석, 그다음은 키워드만",
        "Análise ao vivo em %lld leituras por dia; depois, palavras-chave"),
    "Make this book better next time": (
        "Que este libro suene mejor la próxima vez", "Rendre ce livre meilleur la prochaine fois", "Dieses Buch nächstes Mal besser machen",
        "次はこの本をもっとよく", "다음엔 이 책을 더 좋게", "Deixar este livro melhor da próxima vez"),
    "Manage subscription": ("Gestionar suscripción", "Gérer l’abonnement", "Abo verwalten", "サブスクリプションを管理", "구독 관리", "Gerenciar assinatura"),
    "Members": ("Miembros", "Membres", "Mitglieder", "メンバー", "구성원", "Membros"),
    "New books, with their pictures": (
        "Libros nuevos, con sus dibujos", "Nouveaux livres, avec leurs images", "Neue Bücher, mit ihren Bildern",
        "新しい本を絵ごと分析", "새 책, 그림까지", "Livros novos, com as ilustrações"),
    "Not now": ("Ahora no", "Pas maintenant", "Nicht jetzt", "今はしない", "나중에", "Agora não"),
    "Not set up": ("Sin configurar", "Non configuré", "Nicht eingerichtet", "未参加", "참여 안 함", "Não configurado"),
    "Off: from now on your improvements stay yours. Ones already in shared plans stay there; they have no words in them.": (
        "Desactivado: a partir de ahora tus mejoras son solo tuyas. Las que ya están en planes compartidos se quedan; no contienen texto.",
        "Désactivé : désormais, vos améliorations restent à vous. Celles déjà dans les plans partagés y restent ; elles ne contiennent aucun texte.",
        "Aus: Ab jetzt bleiben deine Verbesserungen bei dir. Die schon in geteilten Plänen bleiben dort; sie enthalten keinen Text.",
        "オフ：これからの改善はあなただけのものです。共有プランに入った改善は残ります（文字は含まれません）。",
        "꺼짐: 이제부터 개선은 나만 써요. 이미 공유 플랜에 들어간 개선은 남아요. 글자는 들어 있지 않아요.",
        "Desativado: daqui em diante suas melhorias ficam só com você. As que já estão em planos compartilhados ficam lá; elas não têm texto."),
    "On a page that wasn't photographed (reading without a book, or a book with only its cover), the words heard are sent for analysis as you read and aren't kept.": (
        "En una página que no se fotografió (leer sin libro, o un libro con solo la portada), las palabras oídas se envían para analizarlas mientras lees y no se guardan.",
        "Sur une page non photographiée (lecture sans livre, ou livre avec seulement sa couverture), les mots entendus sont envoyés pour analyse pendant la lecture et ne sont pas conservés.",
        "Auf einer nicht fotografierten Seite (Lesen ohne Buch oder ein Buch nur mit Cover) werden die gehörten Wörter beim Lesen zur Analyse gesendet und nicht gespeichert.",
        "撮影していないページ（本なしで読むとき、表紙だけの本）では、聞き取った言葉を読みながら分析に送り、分析後は保存しません。",
        "사진을 찍지 않은 페이지(책 없이 읽기, 표지만 찍은 책)에서는 들은 말을 읽는 동안 분석하려고 보내고, 분석 후에는 저장하지 않아요.",
        "Numa página que não foi fotografada (ler sem livro, ou um livro só com a capa), as palavras ouvidas são enviadas para análise enquanto você lê e não são guardadas."),
    "One bookshelf for the whole family": (
        "Una estantería para toda la familia", "Une bibliothèque pour toute la famille", "Ein Bücherregal für die ganze Familie",
        "家族みんなでひとつの本棚", "온 가족이 함께 쓰는 책장", "Uma estante para a família toda"),
    "Only after you mark a sound wrong, give 1–3 stars, or when it notices several problems. Otherwise the reading stays on this phone and adds up with the next ones.": (
        "Solo cuando marcas un sonido como incorrecto, das 1–3 estrellas o se detectan varios problemas. Si no, la lectura se queda en este teléfono y se suma a las siguientes.",
        "Seulement quand vous marquez un son comme faux, donnez 1–3 étoiles, ou qu’il remarque plusieurs problèmes. Sinon, la lecture reste sur ce téléphone et s’ajoute aux suivantes.",
        "Nur wenn du ein Geräusch als falsch markierst, 1–3 Sterne gibst oder mehrere Probleme erkannt werden. Sonst bleibt die Lesung auf diesem Telefon und zählt mit den nächsten zusammen.",
        "効果音を「違う」としたとき、星1〜3をつけたとき、または問題がいくつか見つかったときだけ。それ以外は記録がこの端末に残り、次回以降の分と合わせて数えます。",
        "소리를 ‘틀림’으로 표시하거나 별 1–3개를 주거나 문제가 여러 개 보일 때만 보내요. 그 밖에는 기록이 이 휴대폰에 남아 다음 읽기와 함께 쌓여요.",
        "Só quando você marca um som como errado, dá 1–3 estrelas ou quando ele nota vários problemas. Senão, a leitura fica neste telefone e se soma às próximas."),
    "Only when needed": ("Solo cuando hace falta", "Seulement si nécessaire", "Nur wenn nötig", "必要なときだけ", "필요할 때만", "Só quando necessário"),
    "Only whoever created the family can do this.": (
        "Solo quien creó la familia puede hacerlo.", "Seule la personne qui a créé la famille peut faire cela.", "Nur wer die Familie gegründet hat, kann das tun.",
        "これは家族を作成した人だけができます。", "가족을 만든 사람만 할 수 있어요.", "Só quem criou a família pode fazer isso."),
    "Optional. Sign in to keep your bookshelf when you change phones. Everything works without it.": (
        "Opcional. Inicia sesión para conservar tu estantería al cambiar de teléfono. Todo funciona sin hacerlo.",
        "Facultatif. Connectez-vous pour garder votre bibliothèque en changeant de téléphone. Tout fonctionne sans.",
        "Optional. Melde dich an, um dein Bücherregal beim Telefonwechsel zu behalten. Alles funktioniert auch ohne.",
        "任意です。サインインすると機種変更しても本棚が残ります。サインインしなくてもすべて使えます。",
        "선택 사항이에요. 로그인하면 휴대폰을 바꿔도 책장이 남아요. 로그인하지 않아도 모두 쓸 수 있어요.",
        "Opcional. Inicie sessão para manter sua estante ao trocar de telefone. Tudo funciona sem isso."),
    "Page photos are read on this phone; a small copy is sent for analysis and not kept, unless you turn off “Use the pictures too”.": (
        "Las fotos de las páginas se leen en este teléfono; se envía una copia pequeña para analizarla, que no se guarda, salvo que desactives «Usar también los dibujos».",
        "Les photos des pages sont lues sur ce téléphone ; une petite copie est envoyée pour analyse et n’est pas conservée, sauf si vous désactivez « Utiliser aussi les images ».",
        "Seitenfotos werden auf diesem Telefon gelesen; eine kleine Kopie wird zur Analyse gesendet und nicht gespeichert, außer du schaltest „Auch die Bilder nutzen“ aus.",
        "ページの写真はこの端末で文字を読み取ります。縮小版を分析に送りますが保存しません（「絵も分析する」をオフにすると送りません）。",
        "페이지 사진은 이 휴대폰에서 글자를 읽어요. 작은 사본을 분석하려고 보내지만 저장하지 않아요(‘그림도 분석하기’를 끄면 보내지 않아요).",
        "As fotos das páginas são lidas neste telefone; uma cópia pequena é enviada para análise e não é guardada, a menos que você desative “Usar também as ilustrações”."),
    "PageChime Plus": ("PageChime Plus", "PageChime Plus", "PageChime Plus", "PageChime Plus", "PageChime Plus", "PageChime Plus"),
    "PageChime Plus through your family": (
        "PageChime Plus gracias a tu familia", "PageChime Plus grâce à votre famille", "PageChime Plus über deine Familie",
        "家族の PageChime Plus", "가족의 PageChime Plus", "PageChime Plus pela sua família"),
    "PageChime can learn from your readings: sounds that didn't play, played wrong or late, and pages it lost.": (
        "PageChime puede aprender de tus lecturas: sonidos que no sonaron, sonaron mal o tarde, y páginas que perdió.",
        "PageChime peut apprendre de vos lectures : sons qui n’ont pas joué, ont joué faux ou en retard, et pages perdues.",
        "PageChime kann aus deinen Lesungen lernen: Geräusche, die nicht, falsch oder zu spät kamen, und Seiten, die es verloren hat.",
        "PageChime は読み聞かせから学べます：鳴らなかった、違った、遅れた効果音や、見失ったページ。",
        "PageChime은 읽기에서 배울 수 있어요. 안 난 소리, 틀리거나 늦게 난 소리, 놓친 페이지.",
        "O PageChime pode aprender com suas leituras: sons que não tocaram, tocaram errado ou atrasados, e páginas que ele perdeu."),
    "Photograph the barcode first": (
        "Fotografiar primero el código de barras", "Photographier d’abord le code-barres", "Zuerst den Barcode fotografieren",
        "先にバーコードを撮る", "바코드 먼저 찍기", "Fotografar primeiro o código de barras"),
    "Plus": ("Plus", "Plus", "Plus", "Plus", "Plus", "Plus"),
    "Reading is never limited on the free plan; the limits are only on the AI work that costs money.": (
        "En el plan gratuito leer nunca tiene límite; los límites son solo para el trabajo de IA que cuesta dinero.",
        "Avec la formule gratuite, la lecture n’est jamais limitée ; les limites portent seulement sur le travail de l’IA qui coûte de l’argent.",
        "Im kostenlosen Plan ist Lesen nie begrenzt; die Grenzen gelten nur für KI-Arbeit, die Geld kostet.",
        "無料プランでも読むことは無制限です。制限があるのは費用のかかる AI 分析だけです。",
        "무료 플랜에서도 읽기는 제한이 없어요. 비용이 드는 AI 작업에만 제한이 있어요.",
        "No plano grátis, ler nunca tem limite; os limites são só para o trabalho de IA que custa dinheiro."),
    "Reading records aren't uploaded.": (
        "Los registros de lectura no se suben.", "Les historiques de lecture ne sont pas envoyés.", "Leseprotokolle werden nicht hochgeladen.",
        "読み聞かせの記録はアップロードされません。", "읽기 기록은 업로드하지 않아요.", "Os registros de leitura não são enviados."),
    "Reading without photos": ("Leer sin fotos", "Lire sans photo", "Lesen ohne Fotos", "写真なしで読む", "사진 없이 읽기", "Ler sem fotos"),
    "Remove %@?": ("¿Quitar a %@?", "Retirer %@ ?", "%@ entfernen?", "%@ さんを外しますか？", "%@ 님을 내보낼까요?", "Remover %@?"),
    "Restore purchases": ("Restaurar compras", "Restaurer les achats", "Käufe wiederherstellen", "購入を復元", "구입 내역 복원", "Restaurar compras"),
    "Restoring…": ("Restaurando…", "Restauration…", "Wird wiederhergestellt …", "復元中…", "복원 중…", "Restaurando…"),
    "See what it does": ("Ver qué hace", "Voir ce que ça fait", "Ansehen, was es tut", "内容を見る", "무엇을 하는지 보기", "Ver o que faz"),
    "Send the invite": ("Enviar la invitación", "Envoyer l’invitation", "Einladung senden", "招待を送る", "초대 보내기", "Enviar o convite"),
    "Sends a book's readings (the words heard, which sounds played, what you marked wrong, your rating) and its pages' words through the PageChime server to OpenAI, only when they need it: after you mark a sound wrong, give 1–3 stars, or when several sounds went wrong. The book comes back with better sounds and a new version. The uploaded words are deleted as soon as the book is improved (at the latest after the time you choose); the improved plan has no words and stays. Sharing sends only which sounds go where, as hashes, for books with a photographed barcode. Free: shared improvements aren't limited; without sharing, each book is improved up to %lld times a month, %lld in all.": (
        "Envía las lecturas de un libro (las palabras oídas, qué sonidos sonaron, lo que marcaste como incorrecto, tu valoración) y el texto de sus páginas a OpenAI a través del servidor de PageChime, solo cuando hace falta: si marcas un sonido como incorrecto, das 1–3 estrellas o fallaron varios sonidos. El libro vuelve con mejores sonidos y una nueva versión. El texto subido se elimina en cuanto el libro se mejora (como muy tarde tras el plazo que elijas); el plan mejorado no contiene texto y se queda. Compartir envía solo qué sonido va en cada sitio, como hashes, en libros con el código de barras fotografiado. Gratis: las mejoras compartidas no tienen límite; sin compartir, cada libro se mejora hasta %lld veces al mes, %lld en total.",
        "Envoie les lectures d’un livre (mots entendus, sons joués, ce que vous avez marqué comme faux, votre note) et le texte de ses pages à OpenAI via le serveur PageChime, seulement si nécessaire : quand vous marquez un son comme faux, donnez 1–3 étoiles, ou que plusieurs sons se sont mal passés. Le livre revient avec de meilleurs sons et une nouvelle version. Le texte envoyé est supprimé dès que le livre est amélioré (au plus tard après le délai choisi) ; le plan amélioré ne contient aucun texte et reste. Le partage n’envoie que quels sons vont où, en empreintes, pour les livres dont le code-barres a été photographié. Gratuit : les améliorations partagées sont illimitées ; sans partage, chaque livre est amélioré jusqu’à %lld fois par mois, %lld au total.",
        "Sendet die Lesungen eines Buchs (gehörte Wörter, gespielte Geräusche, was du als falsch markiert hast, deine Bewertung) und den Text seiner Seiten über den PageChime-Server an OpenAI, nur wenn nötig: wenn du ein Geräusch als falsch markierst, 1–3 Sterne gibst oder mehrere Geräusche danebenlagen. Das Buch kommt mit besseren Geräuschen und einer neuen Version zurück. Der hochgeladene Text wird gelöscht, sobald das Buch verbessert ist (spätestens nach der gewählten Zeit); der verbesserte Plan enthält keinen Text und bleibt. Teilen sendet nur, welches Geräusch wohin gehört, als Hashes, für Bücher mit fotografiertem Barcode. Kostenlos: geteilte Verbesserungen sind unbegrenzt; ohne Teilen wird jedes Buch bis zu %lld-mal im Monat verbessert, %lld insgesamt.",
        "必要なとき（効果音を「違う」としたとき、星1〜3をつけたとき、いくつかの効果音がうまくいかなかったとき）だけ、本の読み聞かせ記録（聞き取った言葉、鳴った効果音、「違う」とした箇所、評価）と各ページの文字を PageChime のサーバー経由で OpenAI に送ります。本はよりよい効果音と新しいバージョンで戻ってきます。アップロードした文字は改善が終わるとすぐ削除されます（遅くとも選んだ期間で）。改善後のプランには文字が含まれず、残ります。共有では、バーコードを撮った本について、どこにどの効果音かをハッシュで送るだけです。無料：共有する改善は無制限。共有しない場合は1冊につき月 %lld 回、全体で月 %lld 回まで改善します。",
        "필요할 때만(소리를 ‘틀림’으로 표시하거나 별 1–3개를 주거나 여러 소리가 잘못됐을 때) 책의 읽기 기록(들은 말, 난 소리, ‘틀림’으로 표시한 곳, 평점)과 페이지의 글을 PageChime 서버를 거쳐 OpenAI로 보내요. 책은 더 나은 소리와 새 버전으로 돌아와요. 업로드한 글자는 책이 개선되면 바로 삭제돼요(늦어도 고른 기간 뒤에). 개선된 플랜에는 글자가 없고 남아요. 공유는 바코드를 찍은 책에 대해 어디에 어떤 소리인지 해시로만 보내요. 무료: 공유하는 개선은 제한이 없고, 공유하지 않으면 책마다 한 달에 %lld번, 전체 %lld번까지 개선해요.",
        "Envia as leituras de um livro (as palavras ouvidas, quais sons tocaram, o que você marcou como errado, sua avaliação) e o texto das páginas para a OpenAI pelo servidor do PageChime, só quando necessário: quando você marca um som como errado, dá 1–3 estrelas ou vários sons deram errado. O livro volta com sons melhores e uma nova versão. O texto enviado é apagado assim que o livro é melhorado (no máximo depois do prazo que você escolher); o plano melhorado não tem texto e fica. Compartilhar envia só qual som vai em cada lugar, como hashes, para livros com o código de barras fotografado. Grátis: melhorias compartilhadas não têm limite; sem compartilhar, cada livro é melhorado até %lld vezes por mês, %lld no total."),
    "Share improvements with other families": (
        "Compartir las mejoras con otras familias", "Partager les améliorations avec d’autres familles", "Verbesserungen mit anderen Familien teilen",
        "改善をほかの家族と共有", "다른 가족과 개선 공유하기", "Compartilhar melhorias com outras famílias"),
    "Shared plan v%lld: ": ("Plan compartido v%lld: ", "Plan partagé v%lld : ", "Geteilter Plan v%lld: ", "共有プラン 第%lld版：", "공유 플랜 %lld번째 버전: ", "Plano compartilhado v%lld: "),
    "Sharing is off: this book's improvements stay yours.": (
        "Compartir está desactivado: las mejoras de este libro son solo tuyas.",
        "Le partage est désactivé : les améliorations de ce livre restent à vous.",
        "Teilen ist aus: Die Verbesserungen dieses Buchs bleiben bei dir.",
        "共有はオフ：この本の改善はあなただけのものです。",
        "공유가 꺼져 있어요. 이 책의 개선은 나만 써요.",
        "O compartilhamento está desativado: as melhorias deste livro ficam só com você."),
    "Show my name (%@)": ("Mostrar mi nombre (%@)", "Afficher mon nom (%@)", "Meinen Namen zeigen (%@)", "名前を表示（%@）", "내 이름 보이기(%@)", "Mostrar meu nome (%@)"),
    "Sign in didn't work. Please try again.": (
        "No se pudo iniciar sesión. Inténtalo de nuevo.", "La connexion a échoué. Veuillez réessayer.", "Die Anmeldung hat nicht geklappt. Bitte versuch es noch einmal.",
        "サインインできませんでした。もう一度お試しください。", "로그인하지 못했어요. 다시 시도하세요.", "Não foi possível iniciar sessão. Tente de novo."),
    "Sign in first": ("Inicia sesión primero", "Connectez-vous d’abord", "Zuerst anmelden", "先にサインイン", "먼저 로그인", "Inicie sessão primeiro"),
    "Sign in with Apple": ("Iniciar sesión con Apple", "Se connecter avec Apple", "Mit Apple anmelden", "Apple でサインイン", "Apple로 로그인", "Iniciar sessão com a Apple"),
    "Sign in with Apple to join": (
        "Inicia sesión con Apple para unirte", "Connectez-vous avec Apple pour rejoindre", "Mit Apple anmelden, um beizutreten",
        "Apple でサインインして参加", "Apple로 로그인하고 참여", "Inicie sessão com a Apple para entrar"),
    "Sign in with Apple to start": (
        "Inicia sesión con Apple para empezar", "Connectez-vous avec Apple pour commencer", "Mit Apple anmelden, um zu beginnen",
        "Apple でサインインして始める", "Apple로 로그인하고 시작", "Inicie sessão com a Apple para começar"),
    "Sign out": ("Cerrar sesión", "Se déconnecter", "Abmelden", "サインアウト", "로그아웃", "Encerrar sessão"),
    "Sign out?": ("¿Cerrar sesión?", "Se déconnecter ?", "Abmelden?", "サインアウトしますか？", "로그아웃할까요?", "Encerrar sessão?"),
    "Signed in with Apple": ("Sesión iniciada con Apple", "Connecté avec Apple", "Mit Apple angemeldet", "Apple でサインイン済み", "Apple로 로그인됨", "Sessão iniciada com a Apple"),
    "Signing in…": ("Iniciando sesión…", "Connexion…", "Anmeldung …", "サインイン中…", "로그인 중…", "Iniciando sessão…"),
    "Sound plans shared by ISBN stay: they hold only which sounds go where and unreadable hashes, never the text or photos, can't be traced to you, and other families reading the same book rely on them.": (
        "Los planes de sonido compartidos por ISBN se quedan: solo contienen qué sonido va en cada sitio y hashes ilegibles, nunca el texto ni fotos, no se pueden asociar contigo y otras familias que leen el mismo libro los usan.",
        "Les plans sonores partagés par ISBN restent : ils ne contiennent que quels sons vont où et des empreintes illisibles, jamais le texte ni les photos, ne peuvent pas être reliés à vous, et d’autres familles qui lisent le même livre en dépendent.",
        "Per ISBN geteilte Geräuschpläne bleiben: Sie enthalten nur, welches Geräusch wohin gehört, und unlesbare Hashes, nie Text oder Fotos, lassen sich nicht auf dich zurückführen, und andere Familien mit demselben Buch brauchen sie.",
        "ISBN で共有した効果音プランは残ります。どこにどの効果音かと読めないハッシュだけで、文字や写真は含まれず、あなたとは結びつきません。同じ本を読むほかの家族が使っています。",
        "ISBN으로 공유한 소리 플랜은 남아요. 어디에 어떤 소리인지와 읽을 수 없는 해시만 있고, 글이나 사진은 없으며 나와 연결되지 않아요. 같은 책을 읽는 다른 가족이 써요.",
        "Os planos de som compartilhados por ISBN ficam: só têm qual som vai em cada lugar e hashes ilegíveis, nunca o texto nem fotos, não podem ser ligados a você, e outras famílias que leem o mesmo livro dependem deles."),
    "Start the 7-day free trial": (
        "Empezar la prueba gratuita de 7 días", "Commencer l’essai gratuit de 7 jours", "7 Tage kostenlos testen",
        "7日間の無料トライアルを始める", "7일 무료 체험 시작", "Começar o teste grátis de 7 dias"),
    "Stays": ("Se queda", "Reste", "Bleibt", "残ります", "남아요", "Fica"),
    "Subscribe": ("Suscribirse", "S’abonner", "Abonnieren", "登録する", "구독하기", "Assinar"),
    "Subscribed": ("Suscrito", "Abonné", "Abonniert", "登録済み", "구독 중", "Assinante"),
    "Subscribed, every new book is analyzed with its pictures.": (
        "Con la suscripción, cada libro nuevo se analiza con sus dibujos.",
        "Avec l’abonnement, chaque nouveau livre est analysé avec ses images.",
        "Mit Abo wird jedes neue Buch mit seinen Bildern analysiert.",
        "登録すると、新しい本はすべて絵ごと分析されます。",
        "구독하면 새 책은 모두 그림까지 분석해요.",
        "Com a assinatura, cada livro novo é analisado com as ilustrações."),
    "Subscribed: every new book with its pictures": (
        "Suscrito: cada libro nuevo con sus dibujos", "Abonné : chaque nouveau livre avec ses images", "Abonniert: jedes neue Buch mit seinen Bildern",
        "登録中：新しい本はすべて絵ごと分析", "구독 중: 새 책 모두 그림까지", "Assinante: cada livro novo com as ilustrações"),
    "Subscription": ("Suscripción", "Abonnement", "Abo", "サブスクリプション", "구독", "Assinatura"),
    "Synced": ("Sincronizado", "Synchronisé", "Synchronisiert", "同期済み", "동기화됨", "Sincronizado"),
    "Syncing…": ("Sincronizando…", "Synchronisation…", "Wird synchronisiert …", "同期中…", "동기화 중…", "Sincronizando…"),
    "That didn't work. Check the internet connection and try again.": (
        "No ha funcionado. Revisa la conexión a internet e inténtalo de nuevo.",
        "Cela n’a pas fonctionné. Vérifiez la connexion Internet et réessayez.",
        "Das hat nicht geklappt. Prüfe die Internetverbindung und versuch es noch einmal.",
        "うまくいきませんでした。インターネット接続を確認して、もう一度お試しください。",
        "잘 되지 않았어요. 인터넷 연결을 확인하고 다시 시도하세요.",
        "Não funcionou. Verifique a conexão com a internet e tente de novo."),
    "The PageChime server has OpenAI compare the reading with the book and fix its sounds: adds what was missing, swaps what you marked wrong, picks earlier words for late sounds. The next time you open the book it uses the new plan, and the shelf shows its version.": (
        "El servidor de PageChime hace que OpenAI compare la lectura con el libro y arregle sus sonidos: añade lo que faltaba, cambia lo que marcaste como incorrecto y adelanta los sonidos que llegaron tarde. La próxima vez que abras el libro usará el plan nuevo, y la estantería muestra su versión.",
        "Le serveur PageChime demande à OpenAI de comparer la lecture avec le livre et de corriger ses sons : ajouter ce qui manquait, remplacer ce que vous avez marqué comme faux, avancer les sons en retard. La prochaine fois que vous ouvrirez le livre, il utilisera le nouveau plan, et la bibliothèque affiche sa version.",
        "Der PageChime-Server lässt OpenAI die Lesung mit dem Buch vergleichen und die Geräusche korrigieren: Fehlendes ergänzen, als falsch Markiertes austauschen, verspätete Geräusche früher auslösen. Beim nächsten Öffnen nutzt das Buch den neuen Plan, und das Regal zeigt seine Version.",
        "PageChime のサーバーが OpenAI に読み聞かせと本を照らし合わせてもらい、効果音を直します：足りない音を加え、「違う」とした音を替え、遅れた音を早めます。次に本を開くと新しいプランが使われ、本棚にバージョンが表示されます。",
        "PageChime 서버가 OpenAI에게 읽기와 책을 비교해 소리를 고치게 해요. 빠진 소리는 더하고, ‘틀림’으로 표시한 소리는 바꾸고, 늦은 소리는 더 일찍 나게 해요. 다음에 책을 열면 새 플랜을 쓰고, 책장에 버전이 표시돼요.",
        "O servidor do PageChime pede à OpenAI que compare a leitura com o livro e corrija os sons: acrescenta o que faltava, troca o que você marcou como errado e adianta os sons atrasados. Na próxima vez que você abrir o livro, ele usa o plano novo, e a estante mostra a versão."),
    "The account, the phones and iPads signed in to it, and PageChime's access to your Apple ID": (
        "La cuenta, los teléfonos y iPad con sesión iniciada en ella, y el acceso de PageChime a tu cuenta de Apple",
        "Le compte, les téléphones et iPad qui y sont connectés, et l’accès de PageChime à votre identifiant Apple",
        "Das Konto, die damit angemeldeten Telefone und iPads und der Zugriff von PageChime auf deine Apple-ID",
        "アカウント、サインインしている iPhone と iPad、PageChime による Apple アカウントへのアクセス",
        "계정, 로그인한 휴대폰과 iPad, PageChime의 Apple 계정 사용 권한",
        "A conta, os telefones e iPads conectados a ela e o acesso do PageChime ao seu ID Apple"),
    "The books on this phone stay here and stop syncing. Your books on the server stay too; sign in again to get them back.": (
        "Los libros de este teléfono se quedan aquí y dejan de sincronizarse. Tus libros en el servidor también se quedan; vuelve a iniciar sesión para recuperarlos.",
        "Les livres de ce téléphone restent ici et ne sont plus synchronisés. Vos livres sur le serveur restent aussi ; reconnectez-vous pour les retrouver.",
        "Die Bücher auf diesem Telefon bleiben hier und werden nicht mehr synchronisiert. Deine Bücher auf dem Server bleiben auch; melde dich wieder an, um sie zurückzubekommen.",
        "この端末の本はここに残り、同期しなくなります。サーバー上の本も残るので、もう一度サインインすれば戻ります。",
        "이 휴대폰의 책은 여기 남고 동기화를 멈춰요. 서버의 책도 남으니 다시 로그인하면 되찾을 수 있어요.",
        "Os livros deste telefone ficam aqui e param de sincronizar. Seus livros no servidor também ficam; inicie sessão de novo para recuperá-los."),
    "The books on this phone stay here and sync with your own shelf again.": (
        "Los libros de este teléfono se quedan aquí y vuelven a sincronizarse con tu propia estantería.",
        "Les livres de ce téléphone restent ici et se synchronisent à nouveau avec votre propre bibliothèque.",
        "Die Bücher auf diesem Telefon bleiben hier und werden wieder mit deinem eigenen Regal synchronisiert.",
        "この端末の本はここに残り、あなた自身の本棚とまた同期します。",
        "이 휴대폰의 책은 여기 남고 다시 내 책장과 동기화돼요.",
        "Os livros deste telefone ficam aqui e voltam a sincronizar com sua própria estante."),
    "The books on this phone stay here, as if you'd never signed in.": (
        "Los libros de este teléfono se quedan aquí, como si nunca hubieras iniciado sesión.",
        "Les livres de ce téléphone restent ici, comme si vous ne vous étiez jamais connecté.",
        "Die Bücher auf diesem Telefon bleiben hier, als hättest du dich nie angemeldet.",
        "この端末の本は、サインインしなかった場合と同じようにここに残ります。",
        "이 휴대폰의 책은 로그인하지 않았을 때처럼 여기 남아요.",
        "Os livros deste telefone ficam aqui, como se você nunca tivesse iniciado sessão."),
    "The family is full.": ("La familia está completa.", "La famille est complète.", "Die Familie ist voll.", "家族は満員です。", "가족 인원이 꽉 찼어요.", "A família está cheia."),
    "The family passes to %@, who joined first after you. ": (
        "La familia pasa a %@, que se unió primero después de ti. ",
        "La famille passe à %@, qui l’a rejointe en premier après vous. ",
        "Die Familie geht an %@, die oder der nach dir als Erstes beigetreten ist. ",
        "家族は、あなたの次に早く参加した %@ さんに引き継がれます。",
        "가족은 나 다음으로 가장 먼저 참여한 %@ 님에게 넘어가요. ",
        "A família passa para %@, que entrou primeiro depois de você. "),
    "The family shares one bookshelf. The books on this phone go on it too. What this phone hears while reading stays here.": (
        "La familia comparte una estantería. Los libros de este teléfono también van a ella. Lo que oye este teléfono al leer se queda aquí.",
        "La famille partage une bibliothèque. Les livres de ce téléphone y vont aussi. Ce que ce téléphone entend pendant la lecture reste ici.",
        "Die Familie teilt ein Bücherregal. Die Bücher auf diesem Telefon kommen auch hinein. Was dieses Telefon beim Lesen hört, bleibt hier.",
        "家族はひとつの本棚を共有します。この端末の本も入ります。読み聞かせ中にこの端末が聞き取った言葉はここに残ります。",
        "가족은 책장 하나를 함께 써요. 이 휴대폰의 책도 들어가요. 읽는 동안 이 휴대폰이 들은 말은 여기 남아요.",
        "A família compartilha uma estante. Os livros deste telefone também vão para ela. O que este telefone ouve durante a leitura fica aqui."),
    "The family you created passes to %@, who joined first after you. The books you put on the family's shelf stay there for your family.": (
        "La familia que creaste pasa a %@, que se unió primero después de ti. Los libros que pusiste en la estantería familiar se quedan para tu familia.",
        "La famille que vous avez créée passe à %@, qui l’a rejointe en premier après vous. Les livres que vous avez mis dans la bibliothèque familiale y restent pour votre famille.",
        "Die Familie, die du gegründet hast, geht an %@, die oder der nach dir als Erstes beigetreten ist. Die Bücher, die du ins Familienregal gestellt hast, bleiben dort für deine Familie.",
        "あなたが作った家族は、あなたの次に早く参加した %@ さんに引き継がれます。家族の本棚に入れた本は家族のために残ります。",
        "내가 만든 가족은 나 다음으로 가장 먼저 참여한 %@ 님에게 넘어가요. 가족 책장에 넣은 책은 가족을 위해 남아요.",
        "A família que você criou passa para %@, que entrou primeiro depois de você. Os livros que você colocou na estante da família ficam lá para sua família."),
    "The words heard while reading, which sounds played and when, what you marked wrong, your rating, and the words of the book's pages. Never your voice or the photos.": (
        "Las palabras oídas al leer, qué sonidos sonaron y cuándo, lo que marcaste como incorrecto, tu valoración y el texto de las páginas del libro. Nunca tu voz ni las fotos.",
        "Les mots entendus pendant la lecture, quels sons ont joué et quand, ce que vous avez marqué comme faux, votre note et le texte des pages du livre. Jamais votre voix ni les photos.",
        "Die beim Lesen gehörten Wörter, welche Geräusche wann kamen, was du als falsch markiert hast, deine Bewertung und der Text der Buchseiten. Nie deine Stimme oder die Fotos.",
        "読み聞かせ中に聞き取った言葉、どの効果音がいつ鳴ったか、「違う」とした箇所、評価、本の各ページの文字。声や写真は送りません。",
        "읽는 동안 들은 말, 어떤 소리가 언제 났는지, ‘틀림’으로 표시한 곳, 평점, 책 페이지의 글. 목소리나 사진은 보내지 않아요.",
        "As palavras ouvidas durante a leitura, quais sons tocaram e quando, o que você marcou como errado, sua avaliação e o texto das páginas do livro. Nunca sua voz nem as fotos."),
    "Then every page. If another family shared this book it doesn't count and is as good as ever; if not, the pages are analyzed from their words.": (
        "Después, cada página. Si otra familia compartió este libro, no cuenta y suena igual de bien; si no, las páginas se analizan por su texto.",
        "Puis chaque page. Si une autre famille a partagé ce livre, il ne compte pas et reste aussi bon ; sinon, les pages sont analysées d’après leur texte.",
        "Dann jede Seite. Hat eine andere Familie dieses Buch geteilt, zählt es nicht und ist so gut wie immer; sonst werden die Seiten anhand ihres Texts analysiert.",
        "それから各ページを撮ります。ほかの家族が共有した本なら回数に数えず、いつもどおりの効果。共有されていなければ、ページの文字から分析します。",
        "그다음 모든 페이지를 찍어요. 다른 가족이 공유한 책이면 횟수에 들어가지 않고 효과도 그대로예요. 아니면 페이지 글자로 분석해요.",
        "Depois, cada página. Se outra família compartilhou este livro, ele não conta e fica tão bom quanto sempre; se não, as páginas são analisadas pelo texto."),
    "They stop seeing the family's shelf. The books already on their phone stay there.": (
        "Dejará de ver la estantería familiar. Los libros que ya están en su teléfono se quedan allí.",
        "Cette personne ne verra plus la bibliothèque familiale. Les livres déjà sur son téléphone y restent.",
        "Sie sehen das Familienregal nicht mehr. Die Bücher, die schon auf ihrem Telefon sind, bleiben dort.",
        "相手は家族の本棚を見られなくなります。すでに相手の端末にある本はそのまま残ります。",
        "상대는 가족 책장을 더 이상 볼 수 없어요. 이미 상대 휴대폰에 있는 책은 남아요.",
        "A pessoa deixa de ver a estante da família. Os livros que já estão no telefone dela ficam lá."),
    "This book needs better sounds, but this month's free improvements are used up (%lld per book, %lld in all, without sharing). Your readings are kept and sent next month. Plus improves after every reading that needs it; or turn on sharing in Settings, which has no limit for books with a barcode.": (
        "Este libro necesita mejores sonidos, pero las mejoras gratis de este mes se han agotado (%lld por libro, %lld en total, sin compartir). Tus lecturas se guardan y se envían el mes que viene. Plus mejora tras cada lectura que lo necesite; o activa compartir en Ajustes, sin límite para libros con código de barras.",
        "Ce livre a besoin de meilleurs sons, mais les améliorations gratuites de ce mois sont épuisées (%lld par livre, %lld au total, sans partage). Vos lectures sont gardées et envoyées le mois prochain. Plus améliore après chaque lecture qui en a besoin ; ou activez le partage dans Réglages, illimité pour les livres avec code-barres.",
        "Dieses Buch braucht bessere Geräusche, aber die kostenlosen Verbesserungen dieses Monats sind aufgebraucht (%lld pro Buch, %lld insgesamt, ohne Teilen). Deine Lesungen werden aufbewahrt und nächsten Monat gesendet. Plus verbessert nach jeder Lesung, die es braucht; oder schalte Teilen in den Einstellungen ein, unbegrenzt für Bücher mit Barcode.",
        "この本は効果音の改善が必要ですが、今月の無料改善（共有しない場合、1冊 %lld 回、全体 %lld 回）は使い切りました。今回の記録は端末に残し、来月送ります。Plus なら必要なたびに改善します。または設定で共有をオンにすると、バーコードのある本は無制限です。",
        "이 책은 소리를 개선해야 하지만 이번 달 무료 개선(공유하지 않을 때 책마다 %lld번, 전체 %lld번)을 다 썼어요. 이번 기록은 보관했다가 다음 달에 보내요. Plus는 필요할 때마다 개선해요. 또는 설정에서 공유를 켜면 바코드가 있는 책은 제한이 없어요.",
        "Este livro precisa de sons melhores, mas as melhorias grátis deste mês acabaram (%lld por livro, %lld no total, sem compartilhar). Suas leituras ficam guardadas e são enviadas no mês que vem. O Plus melhora depois de cada leitura que precisar; ou ative o compartilhamento em Ajustes, sem limite para livros com código de barras."),
    "This can't be undone.": ("No se puede deshacer.", "Cette action est irréversible.", "Das kann nicht rückgängig gemacht werden.", "元に戻せません。", "되돌릴 수 없어요.", "Isso não pode ser desfeito."),
    "This invite doesn't work: it was used, cancelled or is over 7 days old. Ask for a new one.": (
        "Esta invitación no sirve: ya se usó, se anuló o tiene más de 7 días. Pide una nueva.",
        "Cette invitation ne fonctionne pas : elle a été utilisée, annulée ou a plus de 7 jours. Demandez-en une nouvelle.",
        "Diese Einladung funktioniert nicht: Sie wurde schon benutzt, widerrufen oder ist älter als 7 Tage. Bitte um eine neue.",
        "この招待は使えません。使用済み、取り消し済み、または7日を過ぎています。新しい招待を頼んでください。",
        "이 초대는 쓸 수 없어요. 이미 썼거나 취소됐거나 7일이 지났어요. 새 초대를 부탁하세요.",
        "Este convite não funciona: já foi usado, cancelado ou tem mais de 7 dias. Peça um novo."),
    "This month's %lld free books are used up": (
        "Se han agotado los %lld libros gratis de este mes", "Les %lld livres gratuits de ce mois sont épuisés", "Die %lld kostenlosen Bücher dieses Monats sind aufgebraucht",
        "今月の無料 %lld 冊を使い切りました", "이번 달 무료 %lld권을 다 썼어요", "Os %lld livros grátis deste mês acabaram"),
    "This month's %lld free books are used up; back on the 1st": (
        "Se han agotado los %lld libros gratis de este mes; vuelven el día 1",
        "Les %lld livres gratuits de ce mois sont épuisés ; retour le 1er",
        "Die %lld kostenlosen Bücher dieses Monats sind aufgebraucht; ab dem 1. wieder da",
        "今月の無料 %lld 冊を使い切りました。1日に戻ります",
        "이번 달 무료 %lld권을 다 썼어요. 1일에 다시 생겨요",
        "Os %lld livros grátis deste mês acabaram; voltam no dia 1"),
    "This subscription is already used on too many phones. Sign out of it on one you no longer use, or contact us.": (
        "Esta suscripción ya se usa en demasiados teléfonos. Ciérrala en uno que ya no uses o contáctanos.",
        "Cet abonnement est déjà utilisé sur trop de téléphones. Déconnectez-le d’un téléphone que vous n’utilisez plus, ou contactez-nous.",
        "Dieses Abo wird schon auf zu vielen Telefonen genutzt. Melde es auf einem ab, das du nicht mehr nutzt, oder kontaktiere uns.",
        "このサブスクリプションはすでに多くの端末で使われています。使っていない端末で解除するか、お問い合わせください。",
        "이 구독은 이미 너무 많은 휴대폰에서 쓰이고 있어요. 더 이상 쓰지 않는 휴대폰에서 해제하거나 문의해 주세요.",
        "Esta assinatura já é usada em telefones demais. Desconecte-a de um que você não usa mais, ou fale conosco."),
    "Too many unused invites. Cancel them, then invite again.": (
        "Demasiadas invitaciones sin usar. Anúlalas y vuelve a invitar.",
        "Trop d’invitations non utilisées. Annulez-les, puis invitez à nouveau.",
        "Zu viele ungenutzte Einladungen. Widerrufe sie und lade dann erneut ein.",
        "未使用の招待が多すぎます。取り消してから、もう一度招待してください。",
        "안 쓴 초대가 너무 많아요. 취소한 다음 다시 초대하세요.",
        "Convites não usados demais. Cancele-os e convide de novo."),
    "Try PageChime Plus free for 7 days": (
        "Prueba PageChime Plus gratis 7 días", "Essayez PageChime Plus gratuitement pendant 7 jours", "PageChime Plus 7 Tage kostenlos testen",
        "PageChime Plus を7日間無料で試す", "PageChime Plus 7일 무료 체험", "Teste o PageChime Plus grátis por 7 dias"),
    "Try everything free for 7 days. Cancel any time in the App Store.": (
        "Pruébalo todo gratis durante 7 días. Cancela cuando quieras en el App Store.",
        "Essayez tout gratuitement pendant 7 jours. Annulez à tout moment dans l’App Store.",
        "Teste alles 7 Tage kostenlos. Jederzeit im App Store kündbar.",
        "7日間すべて無料で試せます。App Store でいつでも解約できます。",
        "7일 동안 모든 기능을 무료로 써 보세요. App Store에서 언제든 취소할 수 있어요.",
        "Teste tudo grátis por 7 dias. Cancele quando quiser na App Store."),
    "Turn on": ("Activar", "Activer", "Einschalten", "オンにする", "켜기", "Ativar"),
    "Unlimited": ("Sin límite", "Illimité", "Unbegrenzt", "無制限", "무제한", "Ilimitado"),
    "Unlimited when shared; otherwise %lld per book and %lld in all a month": (
        "Sin límite si compartes; si no, %lld por libro y %lld en total al mes",
        "Illimité en partageant ; sinon %lld par livre et %lld au total par mois",
        "Unbegrenzt beim Teilen; sonst %lld pro Buch und %lld insgesamt im Monat",
        "共有すれば無制限。共有しない場合は1冊につき月 %lld 回、全体で月 %lld 回",
        "공유하면 무제한. 아니면 한 달에 책마다 %lld번, 전체 %lld번",
        "Ilimitado ao compartilhar; senão, %lld por livro e %lld no total por mês"),
    "Unlimited, shared or not": (
        "Sin límite, compartas o no", "Illimité, partagé ou non", "Unbegrenzt, geteilt oder nicht",
        "共有してもしなくても無制限", "공유 여부와 상관없이 무제한", "Ilimitado, compartilhando ou não"),
    "Up to %lld people. Books sync with everyone's phones.": (
        "Hasta %lld personas. Los libros se sincronizan con los teléfonos de todos.",
        "Jusqu’à %lld personnes. Les livres se synchronisent avec les téléphones de chacun.",
        "Bis zu %lld Personen. Die Bücher werden mit allen Telefonen synchronisiert.",
        "最大 %lld 人。本は全員の端末で同期されます。",
        "최대 %lld명. 책은 모두의 휴대폰에 동기화돼요.",
        "Até %lld pessoas. Os livros sincronizam com os telefones de todos."),
    "Upgrade": ("Mejorar plan", "Passer à Plus", "Upgrade", "アップグレード", "업그레이드", "Fazer upgrade"),
    "Version %lld: improved from your readings": (
        "Versión %lld: mejorada con tus lecturas", "Version %lld : améliorée d’après vos lectures", "Version %lld: anhand deiner Lesungen verbessert",
        "第%lld版：読み聞かせをもとに改善", "%lld번째 버전: 읽기를 바탕으로 개선", "Versão %lld: melhorada com suas leituras"),
    "Version %lld: improved from your readings, %lld sounds added, %lld taken out": (
        "Versión %lld: mejorada con tus lecturas; sonidos añadidos: %lld, quitados: %lld",
        "Version %lld : améliorée d’après vos lectures ; sons ajoutés : %lld, retirés : %lld",
        "Version %lld: anhand deiner Lesungen verbessert; Geräusche hinzugefügt: %lld, entfernt: %lld",
        "第%lld版：読み聞かせをもとに改善。効果音を %lld 個追加、%lld 個削除",
        "%lld번째 버전: 읽기를 바탕으로 개선, 소리 %lld개 추가, %lld개 삭제",
        "Versão %lld: melhorada com suas leituras; sons adicionados: %lld, removidos: %lld"),
    "We don't ask for your email. Sharing your name is up to you; only your family sees it.": (
        "No pedimos tu correo. Compartir tu nombre depende de ti; solo lo ve tu familia.",
        "Nous ne demandons pas votre e-mail. Partager votre nom est votre choix ; seule votre famille le voit.",
        "Wir fragen nicht nach deiner E-Mail. Ob du deinen Namen teilst, entscheidest du; nur deine Familie sieht ihn.",
        "メールアドレスは求めません。名前を共有するかどうかはあなた次第で、見られるのは家族だけです。",
        "이메일은 묻지 않아요. 이름 공유는 직접 정하고, 가족만 볼 수 있어요.",
        "Não pedimos seu e-mail. Compartilhar seu nome é escolha sua; só sua família vê."),
    "What the AI does": ("Qué hace la IA", "Ce que fait l’IA", "Was die KI tut", "AI がすること", "AI가 하는 일", "O que a IA faz"),
    "What's kept on the server": ("Qué se guarda en el servidor", "Ce qui est conservé sur le serveur", "Was auf dem Server gespeichert wird", "サーバーに保存されるもの", "서버에 저장되는 것", "O que fica no servidor"),
    "What's uploaded": ("Qué se sube", "Ce qui est envoyé", "Was hochgeladen wird", "アップロードされるもの", "업로드되는 것", "O que é enviado"),
    "When a reading goes wrong, PageChime can send it to be analyzed and fix the book's sounds for next time.": (
        "Cuando una lectura sale mal, PageChime puede enviarla a analizar y arreglar los sonidos del libro para la próxima vez.",
        "Quand une lecture se passe mal, PageChime peut l’envoyer pour analyse et corriger les sons du livre pour la prochaine fois.",
        "Wenn eine Lesung schiefgeht, kann PageChime sie zur Analyse senden und die Geräusche des Buchs fürs nächste Mal korrigieren.",
        "読み聞かせがうまくいかなかったとき、PageChime は記録を分析に送り、次回に向けて本の効果音を直せます。",
        "읽기가 잘 안 됐을 때 PageChime이 기록을 분석하도록 보내 다음번 책 소리를 고칠 수 있어요.",
        "Quando uma leitura dá errado, o PageChime pode enviá-la para análise e corrigir os sons do livro para a próxima vez."),
    "Will sync when online": ("Se sincronizará con conexión", "Synchronisation une fois en ligne", "Wird synchronisiert, sobald du online bist", "オンラインになると同期します", "온라인이 되면 동기화돼요", "Vai sincronizar quando estiver online"),
    "With “Improve books after reading” on, a book's readings are uploaded when they need it (see above).": (
        "Con «Mejorar los libros tras leer» activado, las lecturas de un libro se suben cuando hace falta (ver arriba).",
        "Avec « Améliorer les livres après la lecture » activé, les lectures d’un livre sont envoyées si nécessaire (voir plus haut).",
        "Mit „Bücher nach dem Lesen verbessern“ werden die Lesungen eines Buchs bei Bedarf hochgeladen (siehe oben).",
        "「読んだあとに本を改善」がオンのとき、必要な本の読み聞かせ記録をアップロードします（上記参照）。",
        "‘읽은 뒤 책 개선’이 켜져 있으면 필요한 책의 읽기 기록을 업로드해요(위 참고).",
        "Com “Melhorar os livros depois da leitura” ativado, as leituras de um livro são enviadas quando necessário (veja acima)."),
    "Works once, within 7 days. They need PageChime and Sign in with Apple.": (
        "Sirve una vez, durante 7 días. Necesitan PageChime e iniciar sesión con Apple.",
        "Valable une fois, sous 7 jours. Il faut PageChime et « Se connecter avec Apple ».",
        "Gilt einmal, 7 Tage lang. Sie brauchen PageChime und „Mit Apple anmelden“.",
        "1回限り、7日以内に使えます。相手には PageChime と Apple でのサインインが必要です。",
        "7일 안에 한 번만 쓸 수 있어요. 상대는 PageChime을 설치하고 Apple로 로그인해야 해요.",
        "Vale uma vez, em até 7 dias. A pessoa precisa do PageChime e de iniciar sessão com a Apple."),
    "You": ("Tú", "Vous", "Du", "自分", "나", "Você"),
    "You can still add this book and read it with sounds. Pick a way, or start the free trial. Back to %lld on the 1st of next month.": (
        "Aún puedes añadir este libro y leerlo con sonidos. Elige una forma o empieza la prueba gratuita. Vuelven a ser %lld el día 1 del mes que viene.",
        "Vous pouvez quand même ajouter ce livre et le lire avec des sons. Choisissez une façon, ou commencez l’essai gratuit. Retour à %lld le 1er du mois prochain.",
        "Du kannst dieses Buch trotzdem hinzufügen und mit Geräuschen lesen. Wähle einen Weg oder starte den kostenlosen Test. Am 1. des nächsten Monats wieder %lld.",
        "この本は今までどおり追加して、効果音つきで読めます。方法を選ぶか、無料トライアルを始めてください。来月1日に %lld 冊に戻ります。",
        "이 책은 그대로 추가하고 소리와 함께 읽을 수 있어요. 방법을 고르거나 무료 체험을 시작하세요. 다음 달 1일에 %lld권으로 돌아와요.",
        "Você ainda pode adicionar este livro e lê-lo com sons. Escolha uma forma ou comece o teste grátis. Volta a %lld no dia 1 do mês que vem."),
    "You don't have to sign in: PageChime works fully without an account, with your books kept on this phone only.": (
        "No hace falta iniciar sesión: PageChime funciona por completo sin cuenta, con tus libros guardados solo en este teléfono.",
        "Pas besoin de vous connecter : PageChime fonctionne entièrement sans compte, vos livres restant seulement sur ce téléphone.",
        "Du musst dich nicht anmelden: PageChime funktioniert ohne Konto vollständig, deine Bücher bleiben nur auf diesem Telefon.",
        "サインインは必須ではありません。アカウントなしでもすべて使え、本はこの端末にだけ保存されます。",
        "로그인하지 않아도 돼요. 계정 없이도 모두 쓸 수 있고, 책은 이 휴대폰에만 저장돼요.",
        "Não é preciso iniciar sessão: o PageChime funciona por completo sem conta, com seus livros guardados só neste telefone."),
    "You leave the family. The books you put on the family's shelf stay there for your family.": (
        "Sales de la familia. Los libros que pusiste en la estantería familiar se quedan para tu familia.",
        "Vous quittez la famille. Les livres que vous avez mis dans la bibliothèque familiale y restent pour votre famille.",
        "Du verlässt die Familie. Die Bücher, die du ins Familienregal gestellt hast, bleiben dort für deine Familie.",
        "家族から退出します。家族の本棚に入れた本は家族のために残ります。",
        "가족에서 나가요. 가족 책장에 넣은 책은 가족을 위해 남아요.",
        "Você sai da família. Os livros que você colocou na estante da família ficam lá para sua família."),
    "You're already in a family. Leave it first to join another.": (
        "Ya estás en una familia. Sal de ella primero para unirte a otra.",
        "Vous êtes déjà dans une famille. Quittez-la d’abord pour en rejoindre une autre.",
        "Du bist schon in einer Familie. Verlass sie zuerst, um einer anderen beizutreten.",
        "すでに家族に参加しています。別の家族に参加するには、先に退出してください。",
        "이미 가족에 참여해 있어요. 다른 가족에 참여하려면 먼저 나가세요.",
        "Você já está em uma família. Saia dela primeiro para entrar em outra."),
    "You're already in a family. Leave it in Settings → Family to join this one.": (
        "Ya estás en una familia. Sal de ella en Ajustes → Familia para unirte a esta.",
        "Vous êtes déjà dans une famille. Quittez-la dans Réglages → Famille pour rejoindre celle-ci.",
        "Du bist schon in einer Familie. Verlass sie unter Einstellungen → Familie, um dieser beizutreten.",
        "すでに家族に参加しています。この家族に参加するには、設定 → 家族 で今の家族から退出してください。",
        "이미 가족에 참여해 있어요. 이 가족에 참여하려면 설정 → 가족에서 지금 가족을 나가세요.",
        "Você já está em uma família. Saia dela em Ajustes → Família para entrar nesta."),
    "You're invited to a family of %lld.": (
        "Te invitan a una familia de %lld personas.", "Vous êtes invité dans une famille de %lld personnes.", "Du bist in eine Familie mit %lld Personen eingeladen.",
        "%lld 人の家族に招待されています。", "%lld명인 가족에 초대받았어요.", "Você foi convidado para uma família de %lld pessoas."),
    "You're no longer in this family.": (
        "Ya no estás en esta familia.", "Vous n’êtes plus dans cette famille.", "Du bist nicht mehr in dieser Familie.",
        "この家族にはもう参加していません。", "이 가족에 더 이상 속해 있지 않아요.", "Você não está mais nesta família."),
    "You're the only one in it: the family and its shelf on the server are deleted. ": (
        "Eres la única persona: la familia y su estantería en el servidor se eliminan. ",
        "Vous êtes seul dans la famille : la famille et sa bibliothèque sur le serveur sont supprimées. ",
        "Du bist allein darin: Die Familie und ihr Regal auf dem Server werden gelöscht. ",
        "家族はあなただけなので、家族とサーバー上の家族の本棚は削除されます。",
        "가족에 나 혼자예요. 가족과 서버의 가족 책장이 삭제돼요. ",
        "Você é a única pessoa: a família e a estante dela no servidor são apagadas. "),
    "You're the only one in your family, so it's deleted too, with the books on its shelf.": (
        "Eres la única persona de tu familia, así que también se elimina, con los libros de su estantería.",
        "Vous êtes seul dans votre famille : elle est donc supprimée aussi, avec les livres de sa bibliothèque.",
        "Du bist allein in deiner Familie, daher wird sie auch gelöscht, mit den Büchern in ihrem Regal.",
        "家族はあなただけなので、家族も家族の本棚の本と一緒に削除されます。",
        "가족에 나 혼자라서 가족과 가족 책장의 책도 함께 삭제돼요.",
        "Você é a única pessoa da sua família, então ela também é apagada, com os livros da estante."),
    "Your books are kept on the PageChime server and appear on every iPhone and iPad signed in with this Apple ID.": (
        "Tus libros se guardan en el servidor de PageChime y aparecen en todos los iPhone y iPad con esta cuenta de Apple.",
        "Vos livres sont conservés sur le serveur PageChime et apparaissent sur chaque iPhone et iPad connecté avec cet identifiant Apple.",
        "Deine Bücher liegen auf dem PageChime-Server und erscheinen auf jedem iPhone und iPad, das mit dieser Apple-ID angemeldet ist.",
        "本は PageChime のサーバーに保存され、この Apple アカウントでサインインしたすべての iPhone と iPad に表示されます。",
        "책은 PageChime 서버에 저장되고 이 Apple 계정으로 로그인한 모든 iPhone과 iPad에 나타나요.",
        "Seus livros ficam no servidor do PageChime e aparecem em todos os iPhones e iPads com este ID Apple."),
    "Your family": ("Tu familia", "Votre famille", "Deine Familie", "あなたの家族", "내 가족", "Sua família"),
    "Your family sees you as \"Family member\" and a number.": (
        "Tu familia te ve como «Familiar» y un número.",
        "Votre famille vous voit comme « Membre de la famille » et un numéro.",
        "Deine Familie sieht dich als „Familienmitglied“ mit einer Nummer.",
        "家族からは「家族」と番号で表示されます。",
        "가족에게는 ‘가족’과 번호로 보여요.",
        "Sua família vê você como “Familiar” e um número."),
    "Your family shares this bookshelf: books anyone adds appear on everyone's phones.": (
        "Tu familia comparte esta estantería: los libros que añade cualquiera aparecen en los teléfonos de todos.",
        "Votre famille partage cette bibliothèque : les livres ajoutés par l’un apparaissent sur les téléphones de tous.",
        "Deine Familie teilt dieses Bücherregal: Bücher, die jemand hinzufügt, erscheinen auf allen Telefonen.",
        "家族でこの本棚を共有しています。誰かが追加した本は全員の端末に表示されます。",
        "가족이 이 책장을 함께 써요. 누가 추가한 책이든 모두의 휴대폰에 나타나요.",
        "Sua família compartilha esta estante: os livros que alguém adiciona aparecem nos telefones de todos."),
    "Your improvement goes into the shared plan once another family makes the same change.": (
        "Tu mejora entra en el plan compartido cuando otra familia hace el mismo cambio.",
        "Votre amélioration entre dans le plan partagé quand une autre famille fait la même modification.",
        "Deine Verbesserung kommt in den geteilten Plan, sobald eine andere Familie dieselbe Änderung macht.",
        "ほかの家族も同じ変更をすると、あなたの改善が共有プランに入ります。",
        "다른 가족도 같은 변경을 하면 내 개선이 공유 플랜에 들어가요.",
        "Sua melhoria entra no plano compartilhado quando outra família faz a mesma mudança."),
    "Your improvements were shared with other families (%lld %@). Thank you!": (
        "Tus mejoras se compartieron con otras familias (cambios adoptados: %1$lld). ¡Gracias!",
        "Vos améliorations ont été partagées avec d’autres familles (modifications adoptées : %1$lld). Merci !",
        "Deine Verbesserungen wurden mit anderen Familien geteilt (übernommene Änderungen: %1$lld). Danke!",
        "あなたの改善はほかの家族と共有されました（採用 %1$lld 件）。ありがとうございます！",
        "내 개선이 다른 가족과 공유됐어요(채택 %1$lld건). 고마워요!",
        "Suas melhorias foram compartilhadas com outras famílias (mudanças adotadas: %1$lld). Obrigado!"),
    "Your voice is never recorded. The words heard while reading, which sounds played and what you marked wrong are kept on this phone for up to 30 days.": (
        "Tu voz nunca se graba. Las palabras oídas al leer, qué sonidos sonaron y lo que marcaste como incorrecto se guardan en este teléfono hasta 30 días.",
        "Votre voix n’est jamais enregistrée. Les mots entendus pendant la lecture, les sons joués et ce que vous avez marqué comme faux sont conservés sur ce téléphone jusqu’à 30 jours.",
        "Deine Stimme wird nie aufgenommen. Die beim Lesen gehörten Wörter, welche Geräusche kamen und was du als falsch markiert hast, bleiben bis zu 30 Tage auf diesem Telefon.",
        "声は録音しません。読み聞かせ中に聞き取った言葉、鳴った効果音、「違う」とした箇所は、この端末に最長30日保存されます。",
        "목소리는 녹음하지 않아요. 읽는 동안 들은 말, 난 소리, ‘틀림’으로 표시한 곳은 이 휴대폰에 최대 30일 보관돼요.",
        "Sua voz nunca é gravada. As palavras ouvidas durante a leitura, quais sons tocaram e o que você marcou como errado ficam neste telefone por até 30 dias."),
    "until %@": ("hasta el %@", "jusqu’au %@", "bis %@", "%@まで", "%@까지", "até %@"),
    "v%lld": ("v%lld", "v%lld", "v%lld", "第%lld版", "%lld번째 버전", "v%lld"),
}


def main():
    with open(CATALOG) as f:
        catalog = json.load(f)
    strings = catalog["strings"]
    missing, added = [], 0
    for key, entry in strings.items():
        if key.startswith("NS") or entry.get("shouldTranslate") is False:
            continue
        locs = entry.setdefault("localizations", {})
        if all(lang in locs for lang in LANGS):
            continue
        values = T.get(key)
        if values is None:
            missing.append(key)
            continue
        for lang, value in zip(LANGS, values):
            if lang not in locs:
                locs[lang] = {"stringUnit": {"state": "needs_review", "value": value}}
                added += 1
    for key in T:
        if key not in strings:
            print(f"not in the catalog (skipped): {key!r}", file=sys.stderr)
    with open(CATALOG, "w") as f:
        json.dump(catalog, f, ensure_ascii=False, indent=2, separators=(",", " : "), sort_keys=True)
        f.write("\n")
    print(f"{added} translations added")
    if missing:
        sys.exit("no translation for: " + ", ".join(repr(k) for k in missing))


if __name__ == "__main__":
    main()

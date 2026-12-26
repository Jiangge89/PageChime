#!/usr/bin/env python3
"""The sounds' names in every app language, written to PageChime/Sounds.xcstrings.

A sound without a line here shows its English name, made from its ID
("wolf_howl" → "Wolf howl"). Add one for each sound added to the library, then
run from the repository root: python3 scripts/sound-names.py
"""
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LANGS = ["zh-Hans", "zh-Hant", "es", "fr", "de", "ja", "ko", "pt"]

# English only where the ID reads badly.
ENGLISH = {"rain_light": "Light rain", "wind_trees": "Wind in the trees"}

NAMES = """
airplane|飞机|飛機|Avión|Avion|Flugzeug|飛行機|비행기|Avião
ambulance_siren|救护车警笛|救護車警笛|Sirena de ambulancia|Sirène d'ambulance|Krankenwagensirene|救急車のサイレン|구급차 사이렌|Sirene de ambulância
bell|铃声|鈴聲|Campana|Cloche|Glocke|ベル|종소리|Sino
bird_chirp|鸟叫|鳥叫|Canto de pájaro|Chant d'oiseau|Vogelgezwitscher|鳥のさえずり|새소리|Canto de pássaro
boat|小船|小船|Barco|Bateau|Boot|船|배|Barco
bulldozer|推土机|推土機|Excavadora de empuje|Bulldozer|Planierraupe|ブルドーザー|불도저|Trator de esteira
bus|公交车|公車|Autobús|Bus|Bus|バス|버스|Ônibus
campfire|篝火|營火|Fogata|Feu de camp|Lagerfeuer|たき火|모닥불|Fogueira
car|汽车|汽車|Coche|Voiture|Auto|車|자동차|Carro
cat_meow|猫叫|貓叫|Maullido|Miaulement|Katzenmiauen|猫の鳴き声|고양이 울음|Miado
cave_drips|山洞滴水|山洞滴水|Goteo en la cueva|Gouttes dans la grotte|Tropfen in der Höhle|洞窟のしずく|동굴 물방울|Gotas na caverna
chicken_cluck|母鸡咯咯叫|母雞咯咯叫|Cacareo de gallina|Gloussement de poule|Hühnergackern|にわとりの鳴き声|암탉 소리|Cacarejo de galinha
child_crying|孩子哭|孩子哭|Llanto de niño|Pleurs d'enfant|Weinendes Kind|子どもの泣き声|아이 울음|Choro de criança
children_playing|孩子玩耍|孩子玩耍|Niños jugando|Enfants qui jouent|Spielende Kinder|遊ぶ子どもたち|노는 아이들|Crianças brincando
clock_tick|时钟滴答|時鐘滴答|Tictac del reloj|Tic-tac d'horloge|Uhrticken|時計のチクタク|시계 똑딱|Tique-taque do relógio
cow_moo|牛叫|牛叫|Mugido de vaca|Meuglement de vache|Kuhmuhen|牛の鳴き声|소 울음|Mugido de vaca
crowd_cheer|人群欢呼|人群歡呼|Gente vitoreando|Foule en liesse|Jubelnde Menge|歓声|환호성|Torcida vibrando
dinosaur_roar|恐龙吼叫|恐龍吼叫|Rugido de dinosaurio|Rugissement de dinosaure|Dinosauriergebrüll|恐竜のほえ声|공룡 포효|Rugido de dinossauro
dog_bark|*Dog bark
door_creak|门吱呀响|門吱呀響|Puerta que chirría|Porte qui grince|Knarrende Tür|ドアのきしむ音|문 삐걱거림|Porta rangendo
door_knock|敲门|敲門|Golpes en la puerta|Toc toc à la porte|Klopfen an der Tür|ドアのノック|노크 소리|Batida na porta
door_open|开门|開門|Puerta que se abre|Porte qui s'ouvre|Tür geht auf|ドアが開く音|문 열리는 소리|Porta abrindo
door_slam|砰地关门|砰地關門|Portazo|Porte qui claque|Zuschlagende Tür|ドアがバタンと閉まる音|문 쾅 닫히는 소리|Porta batendo
dragon_roar|龙吼|龍吼|Rugido de dragón|Rugissement de dragon|Drachengebrüll|ドラゴンのほえ声|용 포효|Rugido de dragão
drill|钻机|鑽機|Taladro|Perceuse|Bohrer|ドリル|드릴|Furadeira
duck_quack|鸭子嘎嘎叫|鴨子嘎嘎叫|Graznido de pato|Coin-coin de canard|Entenquaken|あひるの鳴き声|오리 꽥꽥|Grasnado de pato
elephant_trumpet|大象叫|大象叫|Barrito de elefante|Barrissement d'éléphant|Elefantentröten|ゾウの鳴き声|코끼리 울음|Barrido de elefante
excavator|挖掘机|挖土機|Excavadora|Pelleteuse|Bagger|ショベルカー|굴착기|Escavadeira
farm_ambience|农场的声音|農場的聲音|Sonidos de granja|Sons de la ferme|Bauernhofgeräusche|農場の音|농장 소리|Sons da fazenda
farm_ambience.scene|农场|農場|Granja|Ferme|Bauernhof|農場|농장|Fazenda
fire_truck_siren|消防车警笛|消防車警笛|Sirena de bomberos|Sirène de pompiers|Feuerwehrsirene|消防車のサイレン|소방차 사이렌|Sirene de bombeiros
footsteps|脚步声|腳步聲|Pasos|Bruits de pas|Schritte|足音|발소리|Passos
forest_ambience|森林的声音|森林的聲音|Sonidos del bosque|Sons de la forêt|Waldgeräusche|森の音|숲 소리|Sons da floresta
forest_ambience.scene|森林|森林|Bosque|Forêt|Wald|森|숲|Floresta
fox_bark|狐狸叫|狐狸叫|Aullido de zorro|Glapissement de renard|Fuchsbellen|キツネの鳴き声|여우 울음|Latido de raposa
frog_croak|青蛙呱呱叫|青蛙呱呱叫|Croar de rana|Coassement de grenouille|Froschquaken|カエルの鳴き声|개구리 울음|Coaxar de sapo
giant_footsteps|巨人的脚步|巨人的腳步|Pasos de gigante|Pas de géant|Riesenschritte|巨人の足音|거인 발소리|Passos de gigante
giraffe_hum|长颈鹿低哼|長頸鹿低哼|Zumbido de jirafa|Fredonnement de girafe|Giraffensummen|キリンの鳴き声|기린 소리|Zumbido de girafa
harvester|收割机|收割機|Cosechadora|Moissonneuse|Mähdrescher|コンバイン|콤바인|Colheitadeira
helicopter|直升机|直升機|Helicóptero|Hélicoptère|Hubschrauber|ヘリコプター|헬리콥터|Helicóptero
horse_neigh|马叫|馬叫|Relincho de caballo|Hennissement de cheval|Pferdewiehern|馬のいななき|말 울음|Relincho de cavalo
laughter|笑声|笑聲|Risas|Rires|Lachen|笑い声|웃음소리|Risadas
lion_roar|狮子吼|獅子吼|Rugido de león|Rugissement de lion|Löwengebrüll|ライオンのほえ声|사자 포효|Rugido de leão
magic_sparkle|魔法闪光|魔法閃光|Destello mágico|Étincelles magiques|Magisches Funkeln|魔法のきらめき|마법 반짝임|Brilho mágico
monkey_call|猴子叫|猴子叫|Grito de mono|Cri de singe|Affengeschrei|サルの鳴き声|원숭이 소리|Grito de macaco
mouse_squeak|老鼠吱吱叫|老鼠吱吱叫|Chillido de ratón|Couinement de souris|Mäusepiepsen|ネズミの鳴き声|쥐 찍찍|Guincho de rato
night_ambience|夜晚的声音|夜晚的聲音|Sonidos de la noche|Sons de la nuit|Nachtgeräusche|夜の音|밤 소리|Sons da noite
night_ambience.scene|夜晚|夜晚|Noche|Nuit|Nacht|夜|밤|Noite
ocean_waves|海浪|海浪|Olas del mar|Vagues de l'océan|Meereswellen|海の波|바다 파도|Ondas do mar
owl_hoot|猫头鹰叫|貓頭鷹叫|Ulular de búho|Hululement de hibou|Eulenruf|フクロウの鳴き声|부엉이 소리|Pio de coruja
pig_oink|猪叫|豬叫|Gruñido de cerdo|Grognement de cochon|Schweinegrunzen|ブタの鳴き声|돼지 꿀꿀|Grunhido de porco
police_siren|警车警笛|警車警笛|Sirena de policía|Sirène de police|Polizeisirene|パトカーのサイレン|경찰차 사이렌|Sirene de polícia
rain_light|小雨|小雨|Lluvia suave|Pluie légère|Leichter Regen|小雨|가랑비|Chuva leve
rooster_crow|公鸡打鸣|公雞啼叫|Canto del gallo|Chant du coq|Hahnenschrei|おんどりの鳴き声|수탉 울음|Canto do galo
running|跑步声|跑步聲|Carrera|Course|Rennen|走る音|달리는 소리|Corrida
sheep_baa|羊叫|羊叫|Balido de oveja|Bêlement de mouton|Schafblöken|ヒツジの鳴き声|양 울음|Balido de ovelha
ship_horn|轮船汽笛|輪船汽笛|Bocina de barco|Corne de brume|Schiffshorn|船の汽笛|뱃고동|Buzina de navio
snoring|打呼噜|打呼嚕|Ronquidos|Ronflements|Schnarchen|いびき|코 고는 소리|Ronco
squirrel_chirp|松鼠叫|松鼠叫|Chillido de ardilla|Cri d'écureuil|Eichhörnchenkeckern|リスの鳴き声|다람쥐 소리|Som de esquilo
storm|暴风雨|暴風雨|Tormenta|Tempête|Sturm|嵐|폭풍|Tempestade
subway|地铁|地鐵|Metro|Métro|U-Bahn|地下鉄|지하철|Metrô
thunder|*Thunder
tiger_roar|老虎吼|老虎吼|Rugido de tigre|Rugissement de tigre|Tigergebrüll|トラのほえ声|호랑이 포효|Rugido de tigre
tractor|拖拉机|拖拉機|Tractor|Tracteur|Traktor|トラクター|트랙터|Trator
train|火车|火車|Tren|Train|Zug|電車|기차|Trem
water_splash|水花声|水花聲|Chapoteo|Éclaboussures|Wasserplatschen|水しぶき|물 첨벙|Água espirrando
waves_crashing|海浪拍岸|海浪拍岸|Olas rompiendo|Vagues qui se brisent|Brechende Wellen|打ち寄せる波|부서지는 파도|Ondas quebrando
whale_call|鲸鱼叫声|鯨魚叫聲|Canto de ballena|Chant de baleine|Walgesang|クジラの鳴き声|고래 소리|Canto de baleia
wind|风声|風聲|Viento|Vent|Wind|風|바람|Vento
wind_trees|树林里的风|樹林裡的風|Viento en los árboles|Vent dans les arbres|Wind in den Bäumen|木々を渡る風|나무 사이 바람|Vento nas árvores
wolf_growl|狼低吼|狼低吼|Gruñido de lobo|Grondement de loup|Wolfsknurren|オオカミのうなり声|늑대 으르렁|Rosnado de lobo
wolf_howl|狼嚎|狼嚎|Aullido de lobo|Hurlement de loup|Wolfsgeheul|オオカミの遠ぼえ|늑대 울음|Uivo de lobo
zebra_call|斑马叫|斑馬叫|Llamada de cebra|Cri de zèbre|Zebraruf|シマウマの鳴き声|얼룩말 소리|Som de zebra
"""


def main():
    main_catalog = json.load(open(os.path.join(ROOT, "PageChime", "Localizable.xcstrings"), encoding="utf-8"))["strings"]
    strings = {}
    for line in NAMES.strip().splitlines():
        key, *names = line.split("|")
        # "*Dog bark": already in the main catalog, for the first-launch demo.
        if names[0].startswith("*"):
            entry = main_catalog[names[0][1:]]["localizations"]
            names = [entry[lang]["stringUnit"]["value"] for lang in LANGS]
        assert len(names) == len(LANGS), key
        values = dict(zip(LANGS, names))
        # Without an English value Xcode writes the key itself as the name.
        base = key.removesuffix(".scene")
        if base != key:
            base = base.removesuffix("_ambience")
        values["en"] = ENGLISH.get(key, base.replace("_", " ").capitalize())
        strings[key] = {"extractionState": "manual", "localizations": {
            lang: {"stringUnit": {"state": "translated", "value": value}} for lang, value in sorted(values.items())}}

    library = json.load(open(os.path.join(ROOT, "backend", "library-dist", "library.json"), encoding="utf-8"))["sounds"]
    ids = {sound["id"] for sound in library} if isinstance(library, list) else set(library)
    missing = sorted(ids - set(strings))
    assert not missing, f"no names for {missing}"

    with open(os.path.join(ROOT, "PageChime", "Sounds.xcstrings"), "w", encoding="utf-8") as file:
        json.dump({"sourceLanguage": "en", "strings": strings, "version": "1.0"}, file, ensure_ascii=False, indent=2, separators=(",", " : "))
        file.write("\n")
    print(len(strings), "names")


main()

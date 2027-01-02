import { afterEach, describe, expect, it, vi } from "vitest";
import { BUNDLED_CATALOG, UpstreamError } from "../src/analyze";
import { handleRequest } from "../src/index";
import { buildPageMessage, parsePageRequest, sanitizePage } from "../src/page";
import { testEnv } from "./helpers";

const page = `The wind howled around the little house.
Knock, knock! Somebody was at the
door. "Who is there?" asked the duck.
Outside, the rain kept falling.`;

describe("sanitizePage", () => {
  it("keeps cues whose trigger is on the page, ignoring line breaks and punctuation", () => {
    const result = sanitizePage(
      JSON.stringify({
        cues: [
          { id: "door_knock", trigger: "Knock knock" },
          { id: "door_knock", trigger: "somebody was at the door" },
          { id: "dog_bark", trigger: "the dog barked" }, // not on the page
          { id: "made_up", trigger: "asked the duck" },
          { id: "duck_quack", trigger: "asked the duck" },
          { id: "rain_light", trigger: "the rain kept falling" }, // ambience change mid-page
          { id: "owl_hoot" },
        ],
        ambience: ["wind", "dog_bark"],
        upcoming: ["storm", "duck_quack", "nope"],
      }),
      page,
      BUNDLED_CATALOG,
    );
    expect(result.cues).toEqual([
      { id: "door_knock", trigger: "Knock knock" },
      { id: "door_knock", trigger: "somebody was at the door" },
      { id: "duck_quack", trigger: "asked the duck" },
      { id: "rain_light", trigger: "the rain kept falling" },
    ]);
    expect(result.ambience).toEqual(["wind"]);
    expect(result.upcoming).toEqual(["storm"]);
  });

  it("caps cues and handles empty or invalid answers", () => {
    const many = Array.from({ length: 20 }, () => ({ id: "door_knock", trigger: "knock" }));
    expect(sanitizePage(JSON.stringify({ cues: many }), page, BUNDLED_CATALOG).cues).toHaveLength(16);
    expect(sanitizePage("{}", page, BUNDLED_CATALOG)).toEqual({
      cues: [],
      ambience: null,
      ambienceSeconds: null,
      upcoming: [],
      elements: [],
      arrival: null,
      missing: [],
    });
    expect(() => sanitizePage("nope", page, BUNDLED_CATALOG)).toThrow(UpstreamError);
  });

  it("keeps how long the background plays, within bounds", () => {
    const seconds = (answer: object) => sanitizePage(JSON.stringify(answer), page, BUNDLED_CATALOG).ambienceSeconds;
    expect(seconds({ ambience: ["wind"], ambienceSeconds: 45.4 })).toBe(45);
    expect(seconds({ ambience: ["wind"], ambienceSeconds: 900 })).toBe(120);
    expect(seconds({ ambience: ["wind"], ambienceSeconds: 2 })).toBe(10);
    expect(seconds({ cues: [{ id: "rain_light", trigger: "the rain kept falling" }], ambienceSeconds: 60 })).toBe(60);
    // Nothing in the background, or no number: the app's usual time.
    expect(seconds({ ambience: [], ambienceSeconds: 60 })).toBeNull();
    expect(seconds({ ambience: ["wind"], ambienceSeconds: "long" })).toBeNull();
    expect(seconds({ ambience: ["wind"] })).toBeNull();
  });

  it("matches Chinese triggers", () => {
    const result = sanitizePage(
      JSON.stringify({ cues: [{ id: "dog_bark", trigger: "小狗汪汪叫" }] }),
      "早上，\n小狗汪汪叫。",
      BUNDLED_CATALOG,
    );
    expect(result.cues.map((c) => c.id)).toEqual(["dog_bark"]);
  });
});

describe("triggers in the new reading languages", () => {
  // Original sentences, not from any book.
  const cases = [
    { name: "Spanish, accents the photo lost", page: "El lobo aullo bajo la luna.\nDespues llamaron a la puerta.", trigger: "El lobo aulló" },
    { name: "French, curly apostrophe", page: "Puis l'oiseau chanta pres de la foret.", trigger: "l’oiseau chanta" },
    { name: "German, umlaut and ß", page: "Der Bär brummte laut.\nDraußen läuteten die Glocken.", trigger: "Draußen läuteten" },
    { name: "Portuguese, tilde", page: "O cão latiu para a lua.", trigger: "o cao latiu" },
    { name: "Japanese, full-width and no spaces", page: "犬が　ワンワン\nほえました。", trigger: "犬がワンワンほえました" },
    { name: "Korean, Hangul with spaces", page: "강아지가 멍멍\n짖었어요.", trigger: "강아지가 멍멍 짖었어요" },
  ];
  for (const { name, page, trigger } of cases) {
    it(`keeps a trigger that is on the page: ${name}`, () => {
      const result = sanitizePage(JSON.stringify({ cues: [{ id: "dog_bark", trigger }] }), page, BUNDLED_CATALOG);
      expect(result.cues).toEqual([{ id: "dog_bark", trigger }]);
    });
  }

  it("still drops a trigger that isn't on the page", () => {
    const answers = [
      ["El gato maulló.", "el perro ladró"],
      ["猫がニャーとないた。", "犬がほえた"],
      ["고양이가 야옹 울었어요.", "강아지가 멍멍"],
    ];
    for (const [page, trigger] of answers) {
      expect(sanitizePage(JSON.stringify({ cues: [{ id: "dog_bark", trigger }] }), page, BUNDLED_CATALOG).cues).toEqual([]);
    }
  });

  it("keeps Japanese voiced kana apart from unvoiced ones only where it matters", () => {
    // が and か squash the same; the trigger still has to be the page's words.
    const result = sanitizePage(JSON.stringify({ cues: [{ id: "door_knock", trigger: "ドアをトントン" }] }), "だれかがドアをトントンとたたいた。", BUNDLED_CATALOG);
    expect(result.cues).toHaveLength(1);
  });
});

describe("parsePageRequest", () => {
  it("requires text and trims long pages", () => {
    expect(parsePageRequest({ text: " " })).toBeNull();
    expect(parsePageRequest({ text: "x", context: 5 })).toBeNull();
    expect(parsePageRequest({ text: "x".repeat(5000) })?.text).toHaveLength(4000);
  });

  it("takes a picture instead of text, but only a JPEG of sensible size", () => {
    expect(parsePageRequest({ text: "", image: jpeg })?.image).toBe(jpeg);
    expect(parsePageRequest({ text: "", image: "iVBORw0KGgo=" })).toBeNull(); // PNG
    expect(parsePageRequest({ text: "", image: "/9j/" + "A".repeat(400_000) })).toBeNull();
    expect(parsePageRequest({ text: "", image: "/9j/<script>" })).toBeNull();
    expect(parsePageRequest({ text: "x", pageNumber: 0 })).toBeNull();
    expect(parsePageRequest({ text: "x", pageNumber: 2.5 })).toBeNull();
  });
});

const jpeg = "/9j/4AAQSkZJRgABAQ==";

describe("pictures and overview", () => {
  it("sends the picture at low detail with the overview and neighbouring pages", () => {
    const request = parsePageRequest({
      text: "The duck looked out.",
      context: "It was a grey day.",
      next: "Then the thunder came.",
      overview: "Characters: duck (duck_quack).",
      pageNumber: 3,
      image: jpeg,
    })!;
    const message = buildPageMessage(request) as { type: string; text?: string; image_url?: { url: string; detail: string } }[];
    expect(message[0].text).toBe(
      "Book overview (a guess from the words alone; for this page's setting and what is drawn, trust the picture): Characters: duck (duck_quack).\n\nStory so far: It was a grey day.\n\nPage 3: The duck looked out.\n\nNext page begins: Then the thunder came.",
    );
    expect(message[1].image_url).toEqual({ url: `data:image/jpeg;base64,${jpeg}`, detail: "low" });
  });

  it("says when a page has only a picture", () => {
    const message = buildPageMessage(parsePageRequest({ text: " ", image: jpeg, pageNumber: 4, next: "Knock knock." })!) as { text?: string }[];
    expect(message[0].text).toBe("Page 4: (no text on this page, only the picture)");
  });

  it("keeps drawn sounds the cues don't cover, and an arrival sound only for a page without words", () => {
    const answer = JSON.stringify({
      cues: [{ id: "duck_quack", trigger: "asked the duck" }],
      ambience: ["rain_light"],
      elements: ["duck_quack", "dog_bark", "rain_light", "nope"],
      arrival: "thunder",
      upcoming: ["dog_bark", "owl_hoot"],
    });
    const withText = sanitizePage(answer, page, BUNDLED_CATALOG);
    expect(withText.elements).toEqual(["dog_bark"]);
    expect(withText.arrival).toBeNull();
    expect(withText.upcoming).toEqual(["owl_hoot"]);

    const pictureOnly = sanitizePage(answer, "", BUNDLED_CATALOG);
    expect(pictureOnly.cues).toEqual([]);
    expect(pictureOnly.ambience).toEqual(["rain_light"]);
    expect(pictureOnly.elements).toEqual(["duck_quack", "dog_bark"]);
    expect(pictureOnly.arrival).toBe("thunder");
  });
});

describe("POST /v1/analyze-page", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("returns cues for a page", async () => {
    const fetchMock = vi.fn(
      async () =>
        new Response(
          JSON.stringify({
            choices: [{ message: { content: JSON.stringify({ cues: [{ id: "door_knock", trigger: "knock knock" }], ambience: ["wind"] }) } }],
          }),
        ),
    );
    vi.stubGlobal("fetch", fetchMock);
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true" });
    const { token } = (await (
      await handleRequest(new Request("https://api.test/v1/dev-session", { method: "POST" }), env)
    ).json()) as { token: string };
    const post = (body: unknown) =>
      handleRequest(
        new Request("https://api.test/v1/analyze-page", {
          method: "POST",
          headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
          body: JSON.stringify(body),
        }),
        env,
      );

    const response = await post({ text: page });
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({
      cues: [{ id: "door_knock", trigger: "knock knock" }],
      ambience: ["wind"],
      ambienceSeconds: null,
      upcoming: [],
      elements: [],
      arrival: null,
    });
    const sent = JSON.parse((fetchMock.mock.calls[0] as unknown as [string, RequestInit])[1].body as string);
    expect(sent.messages[1].content).toBe(`Page: ${page}`);

    expect((await post({ text: "" })).status).toBe(400);

    // A page with its picture.
    expect((await post({ text: "", image: jpeg, pageNumber: 2 })).status).toBe(200);
    const withPicture = JSON.parse((fetchMock.mock.calls[1] as unknown as [string, RequestInit])[1].body as string);
    expect(withPicture.messages[1].content[1].image_url.detail).toBe("low");
  });
});

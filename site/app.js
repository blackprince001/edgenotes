// The demo deck, the capture box and the example searches. Nothing here is saved or sent anywhere.
const COLOURS = ["yellow", "green", "blue", "purple", "pink", "peach", "coral", "lime"];
const MAX = 6;

let nextId = 5;
let notes = [
  { id: 1, title: "Hello", body: "This is a note. Write in it.\nPress Esc or click away and it goes back on the deck.", colour: 0, side: "right" },
  { id: 2, title: "Things to buy", colour: 1, side: "right", items: [["apples", true], ["bread", false], ["coffee", false]] },
  { id: 3, title: "Blog ideas", body: "how machines learn to add\nwhy my notes live on the edge", colour: 4, side: "right" },
  { id: 4, title: "Trip", body: "book the bus\npack the charger and passport", colour: 2, side: "right" },
];
let open = null; // { note, el }
let fanned = null;

const make = (tag, props = {}, ...children) => {
  const el = Object.assign(document.createElement(tag), props);
  el.append(...children);
  return el;
};
const icon = (path) => {
  const holder = make("template");
  holder.innerHTML = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${path}"/></svg>`;
  return holder.content.firstChild;
};
const ICONS = {
  left: "M4 5v14M20 12H8m5-5-5 5 5 5",
  right: "M20 5v14M4 12h12m-5-5 5 5-5 5",
  bin: "M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13M10 11v5M14 11v5",
  done: "m5 12.5 4.5 4.5L19 7",
};
const colour = (note) => `var(--${COLOURS[note.colour]})`;
const label = (note) => note.title.trim() || (note.body ?? "").trim().split("\n")[0] || "New note";
const other = (side) => (side === "right" ? "left" : "right");

// Decks

const demo = document.getElementById("demo");
const decks = Object.fromEntries(
  ["right", "left"].map((side) => {
    const cards = make("div", { className: "deck__cards" });
    const pill = make("button", { className: "pill", type: "button", onclick: () => fan(side) });
    const el = make("div", { className: `deck deck--${side}` }, pill, cards);
    demo.append(el);
    return [side, { el, cards, pill }];
  }),
);
const add = make("button", { className: "deck__add", type: "button", textContent: "+", onclick: newNote });
add.setAttribute("aria-label", "New note");
decks.right.cards.append(add);

const buttons = new Map();

function draw() {
  for (const [id, el] of buttons) {
    if (!notes.some((note) => note.id === id)) { el.remove(); buttons.delete(id); }
  }
  for (const side of ["right", "left"]) {
    const { el, cards, pill } = decks[side];
    const mine = notes.filter((note) => note.side === side);
    const step = 70;
    mine.forEach((note, i) => {
      let card = buttons.get(note.id);
      const fresh = !card || card.parentNode !== cards;
      if (!card) {
        card = make("button", { type: "button", className: "card", onclick: () => show(note) }, make("span"));
        buttons.set(note.id, card);
      }
      if (fresh) {
        card.classList.add("is-new");
        cards.insertBefore(card, side === "right" ? add : null);
        requestAnimationFrame(() => requestAnimationFrame(() => card.classList.remove("is-new")));
      }
      card.style.cssText = `--i: ${i}; --note: ${colour(note)}; top: ${i * step}px; z-index: ${i}`;
      card.firstChild.textContent = label(note).slice(0, 7);
      card.setAttribute("aria-label", `Open note: ${label(note)}`);
      card.classList.toggle("is-open", open?.note === note);
    });
    const height = mine.length ? (mine.length - 1) * step + 155 : 0;
    add.hidden = notes.length >= MAX;
    if (side === "right") add.style.top = `${height + 14}px`;
    cards.style.height = `${height + (side === "right" ? 48 : 0)}px`;
    el.hidden = side === "left" && !mine.length;
    pill.replaceChildren(...mine.map((note) => { const dash = make("i"); dash.style.setProperty("--note", colour(note)); return dash; }));
    pill.setAttribute("aria-label", `Show the notes on the ${side}`);
  }
  document.getElementById("capture-form").style.setProperty("--next", `var(--${COLOURS[nextId % COLOURS.length]})`);
}

function fan(side) {
  fanned = side;
  for (const key of ["right", "left"]) decks[key].el.classList.toggle("is-fanned", key === side);
  if (side) decks[side].cards.querySelector(".card")?.focus({ preventScroll: true });
}

// An open note

function show(note) {
  if (open) close(false);
  const side = note.side;
  const title = make("input", { type: "text", className: "note__title", value: note.title, placeholder: "Title", maxLength: 60 });
  title.setAttribute("aria-label", "Title");
  title.oninput = () => { note.title = title.value; draw(); };

  let body;
  if (note.items) {
    body = make("div", { className: "note__items" }, ...note.items.map((item) => {
      const box = make("input", { type: "checkbox", checked: item[1], onchange: () => { item[1] = box.checked; } });
      return make("label", {}, box, make("span", { textContent: item[0] }));
    }));
  } else {
    body = make("textarea", { value: note.body, placeholder: "Write something" });
    body.setAttribute("aria-label", "Note");
    body.oninput = () => { note.body = body.value; draw(); };
  }

  const tool = (name, child, onclick) => {
    const button = make("button", { type: "button", title: name, onclick }, child);
    button.setAttribute("aria-label", name);
    return button;
  };
  const swatch = tool("Change colour", make("i"), () => {
    note.colour = (note.colour + 1) % COLOURS.length;
    el.style.setProperty("--note", colour(note));
    draw();
  });
  swatch.className = "note__colour";
  const bar = make("div", { className: "note__bar" },
    swatch,
    make("span", { className: "gap" }),
    tool(`Move to the ${other(side)} side`, icon(ICONS[other(side)]), () => {
      note.side = other(side);
      close();
    }),
    tool("Delete", icon(ICONS.bin), () => { notes = notes.filter((n) => n !== note); close(); }),
    tool("Done", icon(ICONS.done), () => close()),
  );

  const el = make("div", { className: `note note--${side} is-away` },
    make("div", { className: "note__spine" }), make("div", { className: "note__main" }, title, body, bar));
  el.setAttribute("role", "dialog");
  el.setAttribute("aria-label", label(note));
  el.style.setProperty("--note", colour(note));
  // Beside its card, but always whole on the screen.
  const card = buttons.get(note.id)?.getBoundingClientRect();
  el.style.top = `${Math.max(12, Math.min(card?.top ?? 200, innerHeight - 342))}px`;
  demo.append(el);
  open = { note, el };
  draw();
  el.getBoundingClientRect(); // so it slides in from the edge
  el.classList.remove("is-away");
  (note.title || note.items ? (note.items ? title : body) : title).focus({ preventScroll: true });
}

function close(refocus = true) {
  if (!open) return;
  const { note, el } = open;
  open = null;
  if (!note.title.trim() && !note.items && !note.body.trim()) notes = notes.filter((n) => n !== note);
  el.classList.add("is-away");
  el.inert = true;
  setTimeout(() => el.remove(), 400);
  draw();
  if (refocus) {
    if (fanned) fan(notes.some((n) => n.side === note.side) ? note.side : null);
    (buttons.get(note.id) ?? add).focus({ preventScroll: true });
  }
}

function put(note) {
  notes.unshift(note);
  if (notes.length > MAX) notes.pop();
  nextId += 1;
}

function newNote() {
  const note = { id: nextId, title: "", body: "", colour: nextId % COLOURS.length, side: "right" };
  put(note);
  draw();
  show(note);
}

document.addEventListener("keydown", (event) => {
  if (event.key === "Escape") { if (open) close(); else if (fanned) { const side = fanned; fan(null); decks[side].pill.focus(); } }
  if (event.key === "Enter" && (event.metaKey || event.ctrlKey) && open) close();
});
document.addEventListener("pointerdown", (event) => {
  if (open && !open.el.contains(event.target)) close(false);
  if (fanned && !demo.contains(event.target)) fan(null);
});

// Quick capture

const form = document.getElementById("capture-form");
const text = document.getElementById("capture-text");
const grow = () => { text.style.height = "auto"; text.style.height = `${text.scrollHeight}px`; };
text.addEventListener("input", grow);
text.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && !event.shiftKey && !event.isComposing) { event.preventDefault(); form.requestSubmit(); }
});
form.addEventListener("submit", (event) => {
  event.preventDefault();
  const body = text.value.trim();
  if (!body) return text.focus();
  put({ id: nextId, title: "", body, colour: nextId % COLOURS.length, side: "right" });
  draw();
  text.value = "";
  grow();
  document.getElementById("capture-status").textContent = `Saved. “${body.slice(0, 40)}” is on the deck.`;
});

// Searches. These are the app's own results for these notes.

const FOUND = {
  "tooth appointment": [["Dentist", "call the dentist about the crown", "pink"]],
  "pay the apartment": [["Rent", "send the landlord the money on the 28th", "yellow"]],
  "holiday packing": [
    ["Trip to Kumasi", "book the bus, pack the charger and passport", "blue"],
    ["Gift for Ama", "a birthday present, maybe the blue scarf", "peach"],
  ],
};
const tries = document.querySelector(".finder__tries");
tries.append(...Object.keys(FOUND).map((query, i) => {
  const button = make("button", { type: "button", textContent: query, onclick: () => search(query) });
  button.setAttribute("aria-pressed", String(i === 0));
  return button;
}));
function search(query) {
  document.getElementById("finder-query").textContent = query;
  for (const button of tries.children) button.setAttribute("aria-pressed", String(button.textContent === query));
  document.getElementById("finder-results").replaceChildren(...FOUND[query].map(([title, line, tint]) => {
    const row = make("li", {}, make("b", { textContent: title }), make("span", { textContent: line }));
    row.style.setProperty("--note", `var(--${tint})`);
    return row;
  }));
}

for (const el of document.querySelectorAll("[data-js]")) el.hidden = false;
draw();

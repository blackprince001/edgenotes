import SwiftUI

// Deck geometry, in points. Shared with the window code.
let deckLimit = 8
let cardHeight: CGFloat = 155
let cardWidth: CGFloat = 64
let cardTuck: CGFloat = 16 // how much of each card sits past the screen edge
let deckTopPad: CGFloat = 12
let deckWidth: CGFloat = 100
let plusSize: CGFloat = 28
let noteTuck: CGFloat = 20 // how far an open note runs past the screen edge
let pillDash = CGSize(width: 7, height: 18)

/// Vertical distance between card tops. Cards overlap like shingles and
/// squeeze together when there are too many for the screen.
func deckStep(_ count: Int) -> CGFloat {
    let screen = NSScreen.screens.first?.visibleFrame.height ?? 800
    guard count > 1 else { return 70 }
    return min(70, (screen - 140 - cardHeight) / CGFloat(count - 1))
}

/// `plus` leaves room for the round button, which only the main deck has.
func deckHeight(_ count: Int, expanded: Bool, plus: Bool) -> CGFloat {
    if expanded {
        let cards = count > 0 ? CGFloat(count - 1) * deckStep(count) + cardHeight + 14 : 0
        return deckTopPad + cards + (plus ? plusSize + 14 : 0)
    }
    return count > 0 ? CGFloat(count) * (pillDash.height + 5) + 11 : 40
}

// MARK: - Sides

extension Edge {
    /// The edge a deck sits on when the main deck is on this one.
    func forDeck(otherSide: Bool) -> Edge { otherSide ? opposite : self }
}

/// The cards on one deck, in the order the store keeps them (newest first).
/// `landing` is a card being dragged over from the other deck.
func deckCards(_ active: [Note], otherSide: Bool, landing: UUID? = nil) -> [Note] {
    Array(active.lazy.filter { $0.otherSide == otherSide || $0.id == landing }.prefix(deckLimit))
}

/// Whether something dropped at `x` belongs to the second deck: it was let go on the half away from the main one.
func dropsOnOtherSide(x: CGFloat, midX: CGFloat, mainEdge: Edge) -> Bool {
    (x < midX ? Edge.left : .right) != mainEdge
}

/// Names the edge a card on `edge` would move to.
func moveTitle(from edge: Edge) -> String {
    "Move to \(edge.opposite == .left ? "Left" : "Right") Side"
}

/// Rounds only the corners that face into the screen.
private func innerRound(_ radius: CGFloat, _ edge: Edge) -> UnevenRoundedRectangle {
    edge == .right
        ? UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius)
        : UnevenRoundedRectangle(bottomTrailingRadius: radius, topTrailingRadius: radius)
}

/// The note's name, written up the spine of its card.
struct SpineLabel: View {
    let text: String
    var length: CGFloat = 140
    var limit = 14

    var body: some View {
        Text(text.uppercased().prefix(limit))
            .font(.system(size: 11, weight: .bold))
            .kerning(1.4)
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(.black.opacity(0.5))
            .frame(width: length, alignment: .trailing)
            .rotationEffect(.degrees(-90))
            .frame(width: 16, height: length)
    }
}

struct DashedRule: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                path.move(to: CGPoint(x: 0.5, y: 0))
                path.addLine(to: CGPoint(x: 0.5, y: geo.size.height))
            }
            .stroke(.black.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .frame(width: 1)
    }
}

private struct DeckCard: View {
    let note: Note
    let index: Int
    let shown: Bool
    let hovered: Bool
    let edge: Edge
    /// While the deck is dragged, cards come fully off the edge as a loose stack.
    let floating: Bool

    private var shape: UnevenRoundedRectangle {
        floating ? UnevenRoundedRectangle(cornerRadii: .init(topLeading: 16, bottomLeading: 16,
                                                             bottomTrailing: 16, topTrailing: 16))
                 : innerRound(16, edge)
    }

    private var x: CGFloat {
        if !shown { return cardWidth + 60 }
        if floating { return -8 - CGFloat(index) * 1.5 } // whole card inside the window, slightly fanned
        return 20 + cardTuck - CGFloat(index) * 2.5 - (hovered ? 14 : 0)
    }

    var body: some View {
        // Spine on the side facing into the screen, dashed rule just behind it.
        HStack(alignment: .top, spacing: 8) {
            if edge == .left { Spacer(minLength: 0); DashedRule() }
            SpineLabel(text: note.label, length: 60, limit: 7)
                .padding(.top, 14)
                .padding(edge == .right ? .leading : .trailing, 12)
            if edge == .right { DashedRule(); Spacer(minLength: 0) }
        }
        .frame(width: floating ? cardWidth : cardWidth + 20, height: cardHeight)
        .background(noteColor(note.color), in: shape)
        .overlay(alignment: edge == .right ? .topLeading : .topTrailing) { TodoMarker(note: note).padding(.horizontal, 17).padding(.top, 4) }
        .shadow(color: .black.opacity(floating ? 0.3 : hovered ? 0.36 : 0.26), radius: floating ? 8 : hovered ? 10 : 6,
                x: -2 * edge.outward, y: floating ? 5 : 3)
        .rotationEffect(.degrees(hovered || floating ? 0 : -1.5 * edge.outward),
                        anchor: edge == .right ? .trailing : .leading)
        // Docked, the extra 20 pt of width stays past the screen edge, so a lifted card never shows a gap.
        .offset(x: edge.outward * x)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: floating)
        .opacity(shown ? 1 : 0)
        .animation(.spring(response: 0.38, dampingFraction: 0.68).delay(shown ? 0.045 * Double(index) : 0),
                   value: shown)
        .animation(.spring(response: 0.26, dampingFraction: 0.62), value: hovered)
    }
}

/// The card carried by the pointer between decks, in its own little window.
struct DraggedCard: View {
    let note: Note
    let edge: Edge

    var body: some View {
        DeckCard(note: note, index: 0, shown: true, hovered: false, edge: edge, floating: true)
            .offset(x: 8 * edge.outward) // undoes the loose stack's inward nudge
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Where a card dragged across would land.
private struct LandingSlot: View {
    let index: Int
    let edge: Edge

    var body: some View {
        innerRound(16, edge)
            .fill(Color(white: 0.22).opacity(0.35))
            .overlay(innerRound(16, edge).stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])))
            .frame(width: cardWidth - cardTuck + CGFloat(index) * 2.5, height: cardHeight)
    }
}

/// The round button under the deck. Click it for a new note; drag it to move the deck.
private struct DeckButton: View {
    var add: () -> Void
    var addChecklist: () -> Void
    var drag: (DeckDrag) -> Void
    @State private var moved = false

    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.black.opacity(0.7))
            .frame(width: plusSize, height: plusSize)
            .background(Color(white: 0.93).opacity(0.9), in: Circle())
            .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
            .contentShape(Circle())
            .help("Click for a new note (⌥⌘N), right-click for a checklist. Drag to move the deck to either side of the screen.")
            .contextMenu {
                Button("New Note", action: add)
                Button("New Checklist", action: addChecklist)
            }
            // Screen coordinates, so the gesture keeps tracking while its own window moves.
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if value.translation == .zero { moved = false }
                    if moved || hypot(value.translation.width, value.translation.height) > 4 {
                        moved = true
                        drag(.moved(NSEvent.mouseLocation))
                    }
                }
                .onEnded { _ in
                    if moved { drag(.ended(NSEvent.mouseLocation)) } else { add() }
                    moved = false
                })
    }
}

enum DeckDrag {
    case moved(NSPoint)
    case ended(NSPoint)
}

struct DeckView: View {
    @ObservedObject var store: Store
    @ObservedObject var deck: Deck
    var open: (UUID) -> Void
    var add: () -> Void
    var addChecklist: () -> Void
    var drag: (DeckDrag) -> Void
    var dragCard: (UUID, DeckDrag) -> Void
    /// The card the pointer has pulled far enough to count as a drag, not a click.
    @State private var draggedID: UUID?

    var body: some View {
        let notes = deckCards(store.active, otherSide: deck.otherSide, landing: deck.landingID)
        let step = deckStep(notes.count)
        let shown = deck.expanded
        let edge = deck.edge

        ZStack(alignment: edge.alignment) {
            // On hover: cards shingle down the edge, 45 ms apart.
            ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                Group {
                    if note.id == deck.landingID {
                        LandingSlot(index: index, edge: edge)
                    } else {
                        card(note, index: index, shown: shown, edge: edge)
                    }
                }
                .offset(y: deckTopPad + CGFloat(index) * step)
                .zIndex(Double(index))
                .transition(.move(edge: edge == .right ? .trailing : .leading).combined(with: .opacity))
            }

            if !deck.otherSide {
                plusButton(count: notes.count, step: step, shown: shown, edge: edge)
            }
        }
        // Cards close ranks, and the buttons follow, when a note is added or removed.
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: notes.map(\.id))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.alignment)
        .overlay(alignment: edge.alignment) {
            // At rest: a pill with one coloured dash per note.
            VStack(spacing: 5) {
                if notes.isEmpty, !deck.otherSide {
                    Image(systemName: "plus")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: pillDash.width, height: 24)
                }
                ForEach(notes) { note in
                    Capsule().fill(noteColor(note.color)).frame(width: pillDash.width, height: pillDash.height)
                }
            }
            .padding(.vertical, 8)
            .frame(width: 14)
            .background(Color(white: 0.22).opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 3)
            .opacity(shown ? 0 : 1)
            .animation(.easeOut(duration: 0.15), value: shown)
        }
        .captureDrop(into: store)
    }

    /// A click opens the note; a drag carries the card to the other side.
    private func card(_ note: Note, index: Int, shown: Bool, edge: Edge) -> some View {
        DeckCard(note: note, index: index, shown: shown, hovered: deck.hoveredID == note.id, edge: edge,
                 floating: deck.dragging)
            .contentShape(Rectangle())
            // Screen coordinates, so the drag keeps tracking once it leaves this narrow window.
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if value.translation == .zero { draggedID = nil }
                    if draggedID == note.id || hypot(value.translation.width, value.translation.height) > 4 {
                        draggedID = note.id
                        dragCard(note.id, .moved(NSEvent.mouseLocation))
                    }
                }
                .onEnded { _ in
                    if draggedID == note.id { dragCard(note.id, .ended(NSEvent.mouseLocation)) } else { open(note.id) }
                    draggedID = nil
                })
            .contextMenu {
                Button(moveTitle(from: edge)) { store.update(note.id) { $0.otherSide.toggle() } }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(note.label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(note.id) }
            .accessibilityAction(named: moveTitle(from: edge)) { store.update(note.id) { $0.otherSide.toggle() } }
            // An open note's window stands in for its card, so the card vanishes at once.
            .opacity(store.hiddenCardID == note.id || deck.liftedID == note.id ? 0 : 1)
    }

    private func plusButton(count: Int, step: CGFloat, shown: Bool, edge: Edge) -> some View {
        DeckButton(add: add, addChecklist: addChecklist, drag: drag)
            .padding(.horizontal, 8)
            .offset(x: shown ? 0 : 80 * edge.outward,
                    y: deckTopPad + (count == 0 ? 0 : CGFloat(count - 1) * step + cardHeight + 14))
            .opacity(shown ? 1 : 0)
            .animation(.spring(response: 0.38, dampingFraction: 0.68)
                .delay(shown ? 0.045 * Double(count) : 0), value: shown)
            .zIndex(100)
    }
}

struct NoteView: View {
    @ObservedObject var store: Store
    let id: UUID
    var close: () -> Void
    var archive: () -> Void
    var remove: () -> Void

    @FocusState private var bodyFocused: Bool
    @FocusState private var focusedItem: UUID?
    @State private var arrived = false
    @State private var toolbarShown = true
    @State private var hideTask: DispatchWorkItem?
    @State private var showTask: DispatchWorkItem?
    @State private var choosingColor = false
    /// Kept so an empty note, deleted as it slides home, doesn't flip over on the way.
    @State private var lastOtherSide = false

    private let toolbarHeight: CGFloat = 40

    private func binding(_ path: WritableKeyPath<Note, String>) -> Binding<String> {
        Binding(
            get: { store.note(id)?[keyPath: path] ?? "" },
            set: { value in store.update(id) { $0[keyPath: path] = value } }
        )
    }

    // MARK: Toolbar that tucks itself away

    /// Hides the buttons after two quiet seconds, unless the colour palette is open.
    private func scheduleHide() {
        hideTask?.cancel()
        let task = DispatchWorkItem { if !choosingColor { toolbarShown = false } }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: task)
    }

    /// Resting the pointer along the bottom of the note brings the buttons back.
    private func pointer(at location: CGPoint?, height: CGFloat) {
        guard let location, location.y > height - toolbarHeight - 8 else {
            showTask?.cancel()
            showTask = nil
            if toolbarShown { scheduleHide() }
            return
        }
        hideTask?.cancel()
        guard !toolbarShown, showTask == nil else { return }
        let task = DispatchWorkItem { toolbarShown = true; showTask = nil }
        showTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: task)
    }

    var body: some View {
        let note = store.note(id) ?? Note()
        let edge = store.edge.forDeck(otherSide: store.note(id)?.otherSide ?? lastOtherSide)
        let spine = HStack(alignment: .top, spacing: 0) {
            if edge == .left { DashedRule() }
            // Same spine as the deck card, so the card seems to become the note.
            SpineLabel(text: note.label, length: 60, limit: 7)
                .padding(.top, 14)
                .padding(.horizontal, 10)
            if edge == .right { DashedRule() }
        }
        GeometryReader { geo in
            HStack(alignment: .top, spacing: 0) {
                if edge == .right { spine }

                VStack(alignment: .leading, spacing: 0) {
                    TextField("Title", text: binding(\.title))
                        .textFieldStyle(.plain)
                        .font(.custom("Excalifont", size: 24))
                        .padding(.horizontal, 16)
                        .padding(.top, 28) // leaves the top strip free for dragging
                        .onSubmit { focusBody(note) }

                    // On a short note the extra rows give way, so there is always room to write.
                    if geo.size.height >= 220 { NoteExtras(store: store, id: id) }

                    Group {
                        if note.isChecklist {
                            ChecklistEditor(store: store, id: id, focused: $focusedItem)
                        } else {
                            TextEditor(text: binding(\.body))
                                .font(noteFont(size: note.fontSize))
                                .lineSpacing(3)
                                .scrollContentBackground(.hidden)
                                .focused($bodyFocused)
                                .padding(.horizontal, 11)
                        }
                    }
                    .modifier(AttachmentStrip(store: store, id: id, hasRoom: geo.size.height >= 260))
                    .padding(.top, 8)
                    .modifier(RelatedNotes(store: store, id: id, toolbarShown: toolbarShown, hasRoom: geo.size.height >= 320))
                    // With the buttons tucked away, the writing runs to the bottom.
                    .padding(.bottom, toolbarShown ? toolbarHeight : 8)
                }
                .overlay(alignment: .bottom) { toolbar(note) }
                // The end nearest the screen edge sits under the deck.
                .padding(edge == .right ? .trailing : .leading, noteTuck + 52)
                // The writing settles in just behind the card.
                .opacity(arrived ? 1 : 0)
                .offset(x: arrived ? 0 : 18 * edge.outward)
                .animation(.easeOut(duration: 0.3).delay(0.1), value: arrived)

                if edge == .left { spine }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): pointer(at: location, height: geo.size.height)
                case .ended: pointer(at: nil, height: geo.size.height)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: toolbarShown)
        .foregroundStyle(.black.opacity(0.85))
        .tint(.black)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(noteColor(note.color))
        .ignoresSafeArea()
        .environment(\.colorScheme, .light)
        .onAppear { focusBody(note); arrived = true; scheduleHide() }
        .onChange(of: choosingColor) { _, open in if !open { scheduleHide() } }
        .onChange(of: store.note(id)?.otherSide, initial: true) { _, side in if let side { lastOtherSide = side } }
    }

    /// Puts the cursor in the writing: the text, or the first empty checklist item (the last item if none is empty).
    private func focusBody(_ note: Note) {
        if let items = note.items {
            focusedItem = (items.first(where: \.isBlank) ?? items.last)?.id
        } else {
            bodyFocused = true
        }
    }

    /// Switches between text and checklist, then puts the cursor back in the writing.
    private func convert(toChecklist: Bool) {
        store.update(id) { toChecklist ? $0.makeChecklist() : $0.makeText() }
        DispatchQueue.main.async { if let note = store.note(id) { focusBody(note) } }
    }

    private func toolbar(_ note: Note) -> some View {
        HStack(spacing: 14) {
            ColorButton(selected: note.color, showing: $choosingColor) { index in
                store.update(id) { $0.color = index }
            }
            SizeMenu(size: note.fontSize) { size in
                store.update(id) { $0.fontSize = size }
                prefs.set(size, forKey: "defaultFontSize")
            }
            ChecklistMenu(isChecklist: note.isChecklist, convert: convert(toChecklist:)) { change in
                store.update(id) { note in
                    guard var items = note.items else { return }
                    change(&items)
                    note.items = items.isEmpty ? [ChecklistItem()] : items
                }
            }
            Spacer()
            let side = store.edge.forDeck(otherSide: note.otherSide)
            Button { store.update(id) { $0.otherSide.toggle() } } label: {
                Image(systemName: side.opposite == .left ? "arrow.left.to.line" : "arrow.right.to.line")
            }
            .help(moveTitle(from: side))
            .accessibilityLabel(moveTitle(from: side))
            Button(action: archive) { Image(systemName: "archivebox") }
                .help("Archive. Takes the note off the deck; find it under Archived in the menu bar.")
            Button(action: remove) { Image(systemName: "trash") }.help("Delete")
            Button(action: close) { Image(systemName: "checkmark") }.help("Done (⌘↩ or Esc). Saves and puts the note back in the deck.")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.black.opacity(0.6))
        .padding(.horizontal, 16)
        .frame(height: toolbarHeight)
        .frame(maxWidth: .infinity)
        .background(noteColor(note.color))
        .opacity(toolbarShown ? 1 : 0)
        .offset(y: toolbarShown ? 0 : 10)
        .allowsHitTesting(toolbarShown)
    }
}

/// A checklist's items, each with a tick box. Return adds an item, Delete on an empty one removes it,
/// and the arrow keys move between items.
struct ChecklistEditor: View {
    @ObservedObject var store: Store
    let id: UUID
    var focused: FocusState<UUID?>.Binding
    @State private var hoveredItem: UUID?

    private var items: [ChecklistItem] { store.note(id)?.items ?? [] }

    private func change(_ edit: (inout [ChecklistItem]) -> Void) {
        store.update(id) { note in
            guard var items = note.items else { return }
            edit(&items)
            note.items = items
        }
    }

    private func text(_ itemID: UUID) -> Binding<String> {
        Binding(
            get: { items.first { $0.id == itemID }?.text ?? "" },
            set: { value in
                change { items in
                    guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
                    // Pasted line breaks would split the item in the file, so they become spaces.
                    items[i].text = value.replacingOccurrences(of: "\n", with: " ")
                }
            }
        )
    }

    private func toggle(_ itemID: UUID) {
        change { items in
            if let i = items.firstIndex(where: { $0.id == itemID }) { items[i].done.toggle() }
        }
    }

    /// Adds an empty item below this one, unless this one is still empty.
    private func insert(after itemID: UUID) {
        guard let i = items.firstIndex(where: { $0.id == itemID }), !items[i].isBlank else { return }
        let item = ChecklistItem()
        change { $0.insert(item, at: i + 1) }
        focus(item.id)
    }

    /// Focuses on the next pass, once a freshly added row exists.
    private func focus(_ itemID: UUID?) {
        DispatchQueue.main.async { focused.wrappedValue = itemID }
    }

    private func append() {
        if let blank = items.last, blank.isBlank { focused.wrappedValue = blank.id; return }
        let item = ChecklistItem()
        change { $0.append(item) }
        focus(item.id)
    }

    /// Removes the item and moves the cursor to the one above it (or below, for the first).
    private func remove(_ itemID: UUID) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        if items.count == 1 {
            let replacement = ChecklistItem()
            change { $0 = [replacement] }
            if focused.wrappedValue == itemID { focus(replacement.id) }
            return
        }
        let neighbour = i > 0 ? items[i - 1].id : items[1].id
        change { $0.remove(at: i) }
        if focused.wrappedValue == itemID { focus(neighbour) }
    }

    private func move(from itemID: UUID, by offset: Int) -> KeyPress.Result {
        guard let i = items.firstIndex(where: { $0.id == itemID }), items.indices.contains(i + offset)
        else { return .ignored }
        focused.wrappedValue = items[i + offset].id
        return .handled
    }

    var body: some View {
        let size = store.note(id)?.fontSize ?? defaultFontSize
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items) { item in row(item, size: size) }

                Button(action: append) {
                    Label("Add item", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.45))
                }
                .buttonStyle(.plain)
                .padding(.leading, 2)
                .padding(.top, 2)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
    }

    private func row(_ item: ChecklistItem, size: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { toggle(item.id) } label: {
                Image(systemName: item.done ? "checkmark.square.fill" : "square")
                    .font(.system(size: size * 0.8))
                    .foregroundStyle(.black.opacity(item.done ? 0.45 : 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.done ? "Untick \(item.text)" : "Tick \(item.text)")

            TextField("Item", text: text(item.id), axis: .vertical)
                .textFieldStyle(.plain)
                .font(noteFont(size: size))
                .strikethrough(item.done, color: .black.opacity(0.4))
                .opacity(item.done ? 0.45 : 1)
                .focused(focused, equals: item.id)
                .onSubmit { insert(after: item.id) }
                .onKeyPress(.delete) {
                    guard item.isBlank, items.count > 1 else { return .ignored }
                    remove(item.id)
                    return .handled
                }
                .onKeyPress(.upArrow) { move(from: item.id, by: -1) }
                .onKeyPress(.downArrow) { move(from: item.id, by: 1) }

            Button { remove(item.id) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.black.opacity(0.4))
            .opacity(hoveredItem == item.id ? 1 : 0)
            .help("Remove item")
            .accessibilityLabel("Remove \(item.text)")
        }
        .onHover { hoveredItem = $0 ? item.id : (hoveredItem == item.id ? nil : hoveredItem) }
    }
}

/// Turns a note into a checklist and back, and tidies a checklist's ticks.
private struct ChecklistMenu: View {
    let isChecklist: Bool
    var convert: (Bool) -> Void
    var editItems: ((inout [ChecklistItem]) -> Void) -> Void

    var body: some View {
        Menu {
            if isChecklist {
                Button("Uncheck All") { editItems { items in for i in items.indices { items[i].done = false } } }
                Button("Remove Checked Items") { editItems { $0.removeAll(where: \.done) } }
                Divider()
                Button("Make Plain Text") { convert(false) }
            } else {
                Button("Make Checklist") { convert(true) }
            }
        } label: {
            Image(systemName: "checklist")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(isChecklist ? "Checklist" : "Make this note a checklist")
    }
}

/// Makes the note's text bigger or smaller. The last size picked becomes the default for new notes.
private struct SizeMenu: View {
    let size: Double?
    var choose: (Double) -> Void

    var body: some View {
        let points = size ?? defaultFontSize
        Menu {
            Button("Bigger Text") { choose(min(points + 2, 48)) }
            Button("Smaller Text") { choose(max(points - 2, 10)) }
            Button("Default Size") { choose(defaultFontSize) }
            Divider()
            Text("Size: \(Int(points)) pt")
        } label: {
            Image(systemName: "textformat.size")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Text size")
    }
}

/// One swatch showing the note's colour. Click it for the full palette.
private struct ColorButton: View {
    let selected: Int
    @Binding var showing: Bool
    var choose: (Int) -> Void

    var body: some View {
        Button { showing.toggle() } label: {
            Circle()
                .fill(noteColor(selected))
                .overlay(Circle().stroke(.black.opacity(0.45), lineWidth: 1.5))
                .frame(width: 16, height: 16)
        }
        .help("Change colour")
        .popover(isPresented: $showing, arrowEdge: .top) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 10), count: 6), spacing: 10) {
                ForEach(palette.indices, id: \.self) { index in
                    Button { choose(index); showing = false } label: {
                        Circle()
                            .fill(palette[index])
                            .overlay(Circle().stroke(.black.opacity(index == selected ? 0.6 : 0.15),
                                                     lineWidth: index == selected ? 2 : 1))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
    }
}

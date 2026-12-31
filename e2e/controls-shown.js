/**
 * What a control shows, checked on whatever screen is shown (#265,
 * quire#300): the layout spec runs these over every screen, sheet and
 * tab, in every project, so a control added to any of them is checked
 * without anyone remembering to.
 *
 * - cutOff: no control's text is cut. A button's or a link's content
 *   wider or taller than its box, text spilling out of its element, and
 *   a select whose chosen option does not fit it (a select clips its
 *   text inside its own box, where scrollWidth cannot see it: the
 *   Brightness select showed "Syste…").
 * - statesUnseen: every toggle shows whether it is on in how it looks,
 *   not only in aria-pressed (WCAG 1.4.1): its look, and its parts',
 *   differ between on and off.
 * - textContrastShort: a placeholder reads at 4.5:1 against its field
 *   (WCAG 1.4.3), in whatever theme is shown (quire#357). Every other
 *   text colour is written through the stylesheet's proven pairs.
 * - stateCueShort: a chosen tab is told apart by more than a tint
 *   (WCAG 1.4.11): an underline, a border or a bolder weight that the
 *   others do not have (quire#358).
 * - onOffPairs: a setting with two states is a switch (Material 3: a
 *   switch makes a binary selection, its effect immediate), never a
 *   segmented On | Off, nor a lone button pressed on and off (quire#363).
 * - labelsShown: every visible sign-in field is named by a visible label
 *   (a <label for>) that reads at 4.5:1, not by a placeholder that
 *   vanishes as it is typed in (WCAG 3.3.2, 1.3.1; quire#361).
 * - labelInName: a button's accessible name holds the words it shows
 *   (WCAG 2.5.3), so a glyph drawn into its text is not part of it.
 * - switchNotesShown: a switch is its label alone; the line that
 *   describes it is read out and not seen, unless the switch is named in
 *   SWITCH_NOTES_SHOWN with its reason (quire#592).
 * - switchNotesMissing: every switch button's aria-describedby names an
 *   element that has text, so hiding the line did not remove the
 *   description (quire#592).
 * - insetsShort: every control keeps the spacing scale's least inset
 *   from the edges of the container it is drawn in (#331).
 * - coveredByBanner: while the error banner is up, no control outside it
 *   is under it (#374: the banner hid the library's header, the title,
 *   Import and the menu, exactly when a reader needs them).
 * - targetsShort: every control is at least 48 by 48 CSS px, the least
 *   Material and Android's accessibility guidance give a touch target
 *   (Apple's is 44 pt, WCAG 2.5.5's 44 CSS px), so the stylesheet's
 *   base rule is checked on the screen, not only written (quire#403).
 * - strayGrounds: a text element's own ground is the ground behind it
 *   unless it is a control, or a card (a box with an edge, a radius or a
 *   shadow of its own), so a class proven on the card's ground, reused on
 *   the page's, does not leave a strip of the card's colour behind its text
 *   (quire#386: Book info's author).
 * - rowIsTarget: a row that opens a screen (its button ends in a
 *   chevron) is one target: its button spans at least 90% of the row's
 *   width, not a small button in a wide card (#380).
 * - toastClear: while a toast is up, every control beneath it can be
 *   scrolled clear of it, in the room a screen reserves under its last card
 *   (RoomToastClear of src/sheet.bats; the Sync-off toast covered the
 *   About card, #380; quire#1528).
 * - peekAbove: a sheet over the page leaves at least 40% of the window
 *   to the page, so a setting that changes the page can be judged on
 *   it (Material 3's standard sheet; #379).
 * - offScale: the gaps of a sheet, and the padding of its tabs, are
 *   steps of the spacing scale (4, 8, 12, 16, 24 px), none under the
 *   least inset on a side (#379).
 * - sheetReach: every control of a visible sheet can be reached by
 *   scrolling within the sheet: centred in the sheet's scrolling area (what
 *   its sticky head and foot leave, #1184), the
 *   topmost thing at its centre is the control, not the sticky head or
 *   foot (a bottom sheet capped to a short window left its body no room
 *   and Playwright could not click Layout; #379).
 * - inSafeArea: no control or text comes within the spacing scale's
 *   least inset of the screen's safe-area insets, where the system's
 *   bars are drawn over the page (#341).
 */

/** What is cut off on the screen shown: each visible control whose
    content is wider or taller than its box (its label clipped, cut by an
    ellipsis, or spilling over its edges), each visible element of text
    whose text spills out of it (an ellipsis that shortens a title on
    purpose is not counted: the title is whole elsewhere), and each
    visible select narrower than its chosen option needs. The book's own
    page is left out: its columns run past it by design */
export async function cutOff(page) {
  return page.evaluate(() => {
    const controls = 'button, a[href], label, [role=button], [role=menuitem], [role=tab], [role=link], [role=switch], [role=checkbox], [role=radio]';
    const book = document.querySelector('[role=document]');
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const named = e => (e.getAttribute('aria-label') || e.textContent || e.id || e.tagName).trim().slice(0, 40);
    const bad = [];
    for (const e of document.querySelectorAll('body *')) {
      if (book && book.contains(e)) continue;
      if (!shown(e)) continue;
      if (e.matches('select')) {
        // the select as wide as its chosen option alone needs: a copy
        // holding only that option, out of the flow, so no flex or
        // width rule of its row narrows it
        const chosen = e.options[e.selectedIndex];
        if (!chosen) continue;
        const copy = e.cloneNode(false);
        copy.removeAttribute('id');
        copy.append(chosen.cloneNode(true));
        copy.style.cssText = 'position:absolute;visibility:hidden;width:auto;min-width:0;max-width:none;flex:none';
        e.parentElement.append(copy);
        const needs = copy.getBoundingClientRect().width;
        copy.remove();
        const has = e.getBoundingClientRect().width;
        if (needs > has + 1) bad.push(`${named(e)}: "${chosen.text}" needs ${Math.ceil(needs)} px, has ${Math.floor(has)}`);
        continue;
      }
      const style = getComputedStyle(e);
      // what scrolls holds more than it shows by design
      if (/auto|scroll/.test(style.overflowX + style.overflowY)) continue;
      // read out, not shown (1 px and clipped)
      if (e.clientWidth <= 1 && e.clientHeight <= 1) continue;
      const wide = e.scrollWidth > e.clientWidth + 1;
      const tall = e.scrollHeight > e.clientHeight + 1;
      if (e.matches(controls)) {
        if (wide || tall) bad.push(`${named(e)} (${e.clientWidth}x${e.clientHeight} holds ${e.scrollWidth}x${e.scrollHeight})`);
      } else if (wide && style.overflowX === 'visible' && [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim())) {
        bad.push(`${named(e)} (text ${e.scrollWidth} px in ${e.clientWidth})`);
      }
    }
    return bad;
  });
}

/** The visible toggles (aria-pressed) on the screen shown that look the
    same pressed and not: for each, its look and its parts' looks are
    read as it is, then with aria-pressed the other way (set and put back
    at once, nothing clicked), and must differ. Each is named */
export async function statesUnseen(page) {
  return page.evaluate(() => {
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const properties = ['color', 'background-color', 'border-top-color', 'border-left-color', 'border-top-width',
      'box-shadow', 'outline-style', 'font-weight', 'text-decoration-line', 'left', 'right', 'transform', 'opacity'];
    const look = e => [e, ...e.querySelectorAll('*')].map(part => {
      const style = getComputedStyle(part);
      return properties.map(p => style.getPropertyValue(p)).join('|');
    }).join(';');
    const bad = [];
    for (const e of document.querySelectorAll('[aria-pressed]')) {
      if (!shown(e)) continue;
      const was = e.getAttribute('aria-pressed');
      const before = look(e);
      e.setAttribute('aria-pressed', was === 'true' ? 'false' : 'true');
      const after = look(e);
      e.setAttribute('aria-pressed', was);
      if (before === after) bad.push((e.getAttribute('aria-label') || e.textContent || e.id).trim().slice(0, 40));
    }
    return bad;
  });
}

/** The visible fields on the screen shown whose placeholder is under
    4.5:1 against the field's ground, as the page draws it (the colour
    with its opacity over the field's background). Each is named, with
    the ratio */
export async function textContrastShort(page) {
  return page.evaluate(() => {
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const parse = css => {
      const m = css.match(/rgba?\(([^)]+)\)/);
      if (!m) return null;
      const [r, g, b, a = 1] = m[1].split(/[ ,\/]+/).filter(Boolean).map(Number);
      return { r, g, b, a };
    };
    const over = (top, under) => ({
      r: top.r * top.a + under.r * (1 - top.a), g: top.g * top.a + under.g * (1 - top.a), b: top.b * top.a + under.b * (1 - top.a), a: 1,
    });
    const light = c => {
      const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
      return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
    };
    const ground = e => {
      let under = { r: 255, g: 255, b: 255, a: 1 };
      const chain = [];
      for (let a = e; a; a = a.parentElement) chain.push(parse(getComputedStyle(a).backgroundColor));
      for (const c of chain.reverse()) if (c && c.a > 0) under = over(c, under);
      return under;
    };
    const bad = [];
    for (const e of document.querySelectorAll('input[placeholder],textarea[placeholder]')) {
      if (!shown(e) || e.value) continue;
      const style = getComputedStyle(e, '::placeholder');
      const text = parse(style.color);
      if (!text) continue;
      const back = ground(e);
      const drawn = over({ ...text, a: text.a * parseFloat(style.opacity || '1') }, back);
      const [hi, lo] = [light(drawn), light(back)].sort((x, y) => y - x);
      const ratio = (hi + 0.05) / (lo + 0.05);
      if (ratio < 4.5) bad.push(`${e.getAttribute('aria-label') || e.id || e.placeholder}: ${ratio.toFixed(2)}:1`);
    }
    return bad;
  });
}

/** The visible tabs on the screen shown whose chosen one has no cue
    beside its ground: an inset shadow, a border, an underline or a
    weight the other tabs of its list do not have. Each list is named */
export async function stateCueShort(page) {
  return page.evaluate(() => {
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const cue = e => {
      const style = getComputedStyle(e);
      return [style.boxShadow, style.textDecorationLine, style.fontWeight, style.borderBottomWidth, style.outlineStyle].join('|');
    };
    const bad = [];
    for (const list of document.querySelectorAll('[role=tablist]')) {
      if (!shown(list)) continue;
      const tabs = [...list.querySelectorAll('[role=tab]')].filter(shown);
      const chosen = tabs.filter(t => t.getAttribute('aria-selected') === 'true');
      const others = tabs.filter(t => t.getAttribute('aria-selected') !== 'true');
      if (!chosen.length || !others.length) continue;
      if (others.every(o => cue(o) === cue(chosen[0]))) bad.push(list.getAttribute('aria-label') || list.id);
    }
    return bad;
  });
}

/** The visible two-state settings on the screen shown that are not
    switches: a segmented group (.seg) whose buttons are exactly On and
    Off, and a .seg holding one button that is pressed on and off.
    Each is named */
export async function onOffPairs(page) {
  return page.evaluate(() => {
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const bad = [];
    // (.cseg is the collections' chips, which are a list that has one chip at times, not a setting)
    for (const group of document.querySelectorAll('.seg:not(.cseg)')) {
      if (!shown(group)) continue;
      const buttons = [...group.querySelectorAll('button')].filter(shown);
      const names = buttons.map(b => b.textContent.trim()).sort();
      const named = (group.getAttribute('aria-label') || group.id).trim();
      if (names.length === 2 && names[0] === 'Off' && names[1] === 'On') bad.push(`${named}: On | Off`);
      if (buttons.length === 1 && buttons[0].hasAttribute('aria-pressed') && !buttons[0].classList.contains('switch')) bad.push(`${named}: one pressed button`);
    }
    return bad;
  });
}

/** The visible sign-in fields (url, user name and password inputs) on
    the screen shown with no visible label of their own, or with one
    under 4.5:1 against its ground. Each is named */
export async function labelsShown(page) {
  return page.evaluate(() => {
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const parse = css => {
      const m = css.match(/rgba?\(([^)]+)\)/);
      if (!m) return null;
      const [r, g, b, a = 1] = m[1].split(/[ ,\/]+/).filter(Boolean).map(Number);
      return { r, g, b, a };
    };
    const over = (top, under) => ({
      r: top.r * top.a + under.r * (1 - top.a), g: top.g * top.a + under.g * (1 - top.a), b: top.b * top.a + under.b * (1 - top.a), a: 1,
    });
    const light = c => {
      const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
      return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
    };
    const ground = e => {
      let under = { r: 255, g: 255, b: 255, a: 1 };
      const chain = [];
      for (let a = e; a; a = a.parentElement) chain.push(parse(getComputedStyle(a).backgroundColor));
      for (const c of chain.reverse()) if (c && c.a > 0) under = over(c, under);
      return under;
    };
    const bad = [];
    for (const input of document.querySelectorAll('input[type=url],input[type=password],input[type=text]')) {
      if (!shown(input)) continue;
      const labels = [...(input.labels || [])].filter(shown);
      const name = input.getAttribute('aria-label') || input.id;
      if (!labels.length) { bad.push(`${name}: no visible label`); continue; }
      const text = parse(getComputedStyle(labels[0]).color);
      const back = ground(labels[0]);
      const [hi, lo] = [light(over(text, back)), light(back)].sort((x, y) => y - x);
      const ratio = (hi + 0.05) / (lo + 0.05);
      if (ratio < 4.5) bad.push(`${name}: its label reads at ${ratio.toFixed(2)}:1`);
    }
    return bad;
  });
}

/** The visible buttons on the screen shown whose accessible name does
    not hold the words they show (WCAG 2.5.3): one that carries an
    aria-label without its visible text, and one whose text has a drawn
    glyph in it (the chevron a row ends in is the stylesheet's, with an
    empty alternative, never a character of the name). Each is named */
export async function labelInName(page) {
  return page.evaluate(() => {
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const bad = [];
    for (const button of document.querySelectorAll('button')) {
      if (!shown(button)) continue;
      // (an icon button's text is its glyph, in the Private Use Area: its name is its label alone)
      const text = button.textContent.replace(/[\uE000-\uF8FF]/g, '').replace(/\s+/g, ' ').trim();
      if (!text) continue;
      const label = button.getAttribute('aria-label');
      if (label && !label.toLowerCase().includes(text.toLowerCase())) bad.push(`${text.slice(0, 40)} (named ${label.slice(0, 40)})`);
      if (/[\u203A\u00BB\u2192]/.test(text)) bad.push(`${text.slice(0, 40)} (a glyph in its name)`);
    }
    return bad;
  });
}

/** The visible controls on the screen shown that come nearer an edge of
    their container than the spacing scale's least inset (#331): the
    page gives the inset as --space-inset, from style.bats's scale. A
    control's container is its nearest ancestor drawn as a surface of its
    own (a ground other than the one behind it, a border all round, or a
    shadow);
    a control in none is in the window, which the screens' own paddings
    keep it from. The gap is measured from the container's padding box
    (inside its border) to what the control draws: its box when the box
    shows (a ground of its own, a border all round, a shadow), else its content
    (an icon button's glyph, a menu item's text). Across a container
    that scrolls that way only its other sides count, and a control
    scrolled out of it is not measured. The book's own page, and the
    turn's copy of it, are left out. Each is named, with its gap and its
    container */
export async function insetsShort(page) {
  return page.evaluate(() => {
    const least = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--space-inset'));
    if (!(least > 0)) return ['the page gives no --space-inset'];
    const controls = 'button, a[href], select, textarea, input:not([type=hidden]):not([type=file]), [role=button], [role=menuitem], [role=tab], [role=switch], [role=slider]';
    const book = document.querySelector('[role=document]');
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const named = e => (e.getAttribute('aria-label') || e.textContent || e.id || e.tagName).trim().slice(0, 40);
    const painted = colour => colour && colour !== 'transparent' && !/rgba\(.*,\s*0\)$/.test(colour);
    const ground = e => {
      for (let a = e; a; a = a.parentElement) {
        const colour = getComputedStyle(a).backgroundColor;
        if (painted(colour)) return colour;
      }
      return 'none';
    };
    // a box drawn round it: a border on every side (a divider under a
    // bar is a line, not a box)
    const edged = style => ['Top', 'Right', 'Bottom', 'Left'].every(side =>
      parseFloat(style[`border${side}Width`]) > 0 && style[`border${side}Style`] !== 'none' && painted(style[`border${side}Color`]));
    // drawn as a surface of its own: a ground unlike the one behind it,
    // a box or a shadow
    const surface = e => {
      const style = getComputedStyle(e);
      if (edged(style) || style.boxShadow !== 'none') return true;
      return painted(style.backgroundColor) && style.backgroundColor !== ground(e.parentElement);
    };
    const bad = [];
    for (const control of document.querySelectorAll(controls)) {
      if (book && book.contains(control)) continue;
      if (control.closest('[inert]')) continue;
      if (!shown(control)) continue;
      const own = control.getBoundingClientRect();
      // read out, not shown (1 px and clipped)
      if (own.width <= 1 && own.height <= 1) continue;
      let container = control.parentElement;
      while (container && container !== document.body && !surface(container)) container = container.parentElement;
      if (!container || container === document.body || container === document.documentElement) continue;
      const box = container.getBoundingClientRect();
      const style = getComputedStyle(container);
      const inner = {
        left: box.left + parseFloat(style.borderLeftWidth), right: box.right - parseFloat(style.borderRightWidth),
        top: box.top + parseFloat(style.borderTopWidth), bottom: box.bottom - parseFloat(style.borderBottomWidth),
      };
      let drawn = own;
      if (!surface(control)) {
        const range = document.createRange();
        range.selectNodeContents(control);
        const content = range.getBoundingClientRect();
        if (content.width > 0 && content.height > 0) drawn = content;
      }
      // a scroller between them (or the container itself) scrolls that way
      let across = false, down = false;
      for (let a = control.parentElement; a; a = a.parentElement) {
        const s = getComputedStyle(a);
        if (/auto|scroll/.test(s.overflowX) && a.scrollWidth > a.clientWidth + 1) across = true;
        if (/auto|scroll/.test(s.overflowY) && a.scrollHeight > a.clientHeight + 1) down = true;
        if (a === container) break;
      }
      if (down && (own.bottom <= inner.top || own.top >= inner.bottom)) continue;
      if (across && (own.right <= inner.left || own.left >= inner.right)) continue;
      const gaps = [];
      if (!across) gaps.push(['left', drawn.left - inner.left], ['right', inner.right - drawn.right]);
      if (!down) gaps.push(['top', drawn.top - inner.top], ['bottom', inner.bottom - drawn.bottom]);
      const short = gaps.filter(([, gap]) => gap < least - 0.5);
      if (short.length) {
        const where = container.id || container.className || container.tagName;
        bad.push(`${named(control)}: ${short.map(([side, gap]) => `${side} ${Math.round(gap)} px`).join(', ')} from ${where}`);
      }
    }
    return bad;
  });
}

/** The visible controls and text on the screen shown that reach into
    the screen's insets (the system's bars: insets, in CSS px, as given
    to the page's env(safe-area-inset-*)) or within the spacing scale's
    least inset (--space-inset) of them (#341). Each is measured as far
    as it shows: cut to every box between it and the window that clips
    it, and only where it is on top (a veil or a panel over it hides
    it). The book's own page is left out: checkPageMargins measures its
    text. Each is named, with the sides it reaches */
export async function inSafeArea(page, insets) {
  return page.evaluate(insets => {
    const least = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--space-inset'));
    if (!(least > 0)) return ['the page gives no --space-inset'];
    const controls = 'button, a[href], select, textarea, input:not([type=hidden]):not([type=file]), [role=button], [role=menuitem], [role=tab], [role=switch], [role=slider]';
    const book = document.querySelector('[role=document]');
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const named = e => (e.getAttribute('aria-label') || e.textContent || e.id || e.tagName).trim().slice(0, 40);
    const clear = {
      top: insets.top + least, left: insets.left + least,
      right: innerWidth - insets.right - least, bottom: innerHeight - insets.bottom - least,
    };
    // the part of a box that shows: cut to each ancestor that clips
    const seen = (r, e) => {
      let box = { left: r.left, top: r.top, right: r.right, bottom: r.bottom };
      const cut = c => { box = { left: Math.max(box.left, c.left), top: Math.max(box.top, c.top), right: Math.min(box.right, c.right), bottom: Math.min(box.bottom, c.bottom) }; };
      for (let a = e; a && a !== document.documentElement; a = a.parentElement) {
        const s = getComputedStyle(a);
        if (s.overflowX !== 'visible' || s.overflowY !== 'visible') cut(a.getBoundingClientRect());
      }
      cut({ left: 0, top: 0, right: innerWidth, bottom: innerHeight });
      const width = box.right - box.left, height = box.bottom - box.top;
      // (read out, not shown: 1 px and clipped)
      return width > 0.5 && height > 0.5 && (width > 1 || height > 1) ? box : null;
    };
    // the sides of the clear area a shown box reaches past, each where
    // the thing measured is on top
    const reaches = (box, owner) => {
      const bands = {
        top: { ...box, bottom: Math.min(box.bottom, clear.top) },
        bottom: { ...box, top: Math.max(box.top, clear.bottom) },
        left: { ...box, right: Math.min(box.right, clear.left) },
        right: { ...box, left: Math.max(box.left, clear.right) },
      };
      return Object.entries(bands).filter(([, b]) => {
        if (b.right - b.left <= 0.5 || b.bottom - b.top <= 0.5) return false;
        const hit = document.elementFromPoint((b.left + b.right) / 2, (b.top + b.bottom) / 2);
        return hit && owner.contains(hit);
      }).map(([side]) => side);
    };
    // what is drawn through (pointer-events: none) is hit too
    const through = document.createElement('style');
    through.textContent = '*{pointer-events:auto !important}';
    document.head.append(through);
    const bad = [];
    try {
      for (const control of document.querySelectorAll(controls)) {
        if (book && book.contains(control)) continue;
        if (control.closest('[inert]') || !shown(control)) continue;
        const r = control.getBoundingClientRect();
        if (r.width <= 1 && r.height <= 1) continue;
        const box = seen(r, control.parentElement);
        if (!box) continue;
        const sides = reaches(box, control);
        if (sides.length) bad.push(`${named(control)}: ${sides.join(', ')}`);
      }
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      for (let text = walker.nextNode(); text; text = walker.nextNode()) {
        const owner = text.parentElement;
        if (!owner || !text.textContent.trim()) continue;
        if (book && book.contains(owner)) continue;
        if (owner.closest('[inert]') || owner.closest(controls) || !shown(owner)) continue;
        const range = document.createRange();
        range.selectNodeContents(text);
        for (const r of range.getClientRects()) {
          if (r.width <= 1 && r.height <= 1) continue;
          const box = seen(r, owner);
          if (!box) continue;
          const sides = reaches(box, owner);
          if (sides.length) { bad.push(`"${text.textContent.trim().slice(0, 40)}": ${sides.join(', ')}`); break; }
        }
      }
    } finally {
      through.remove();
    }
    return bad;
  }, insets);
}

/** What the error banner (when it is up) is drawn over that the reader
    needs: the header's controls (by default the library's bar: its
    title, shelf, sort, Import and menu), and, on a library that could
    not be read, the text that says why (#library-empty) and the one
    button it offers (#library-try-again). Any part of such a box inside
    the banner's box with the banner on top there is reported, and so is
    an offered button that anything but itself is on top of at its
    centre (a banner, or whatever else), banner or not: a check that
    passed while the remedy was covered is the bug (#374, CI on
    mobile-portrait). The banner's own controls are left out. A banner
    is a fixed overlay and covers whatever is at the foot of a short
    window (a card, as a toast does); these are what it must never hide.
    Each is named. Run on a screen that may raise the banner */
export async function coveredByBanner(page, header = '#library-bar') {
  return page.evaluate(header => {
    const banner = document.getElementById('error-banner');
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const named = e => (e.getAttribute('aria-label') || e.textContent || e.id || e.tagName).trim().slice(0, 40);
    const up = banner && banner.checkVisibility() && banner.getClientRects().length > 0;
    const over = up ? banner.getBoundingClientRect() : null;
    const controls = 'button, a[href], select, textarea, input:not([type=hidden]):not([type=file]), [role=button], [role=menuitem], [role=tab], [role=switch], [role=slider], #import-button';
    const bad = [];
    const covered = e => {
      if (!up) return false;
      const box = e.getBoundingClientRect();
      const x = Math.max(box.left, over.left), right = Math.min(box.right, over.right);
      const y = Math.max(box.top, over.top), bottom = Math.min(box.bottom, over.bottom);
      if (right - x <= 1 || bottom - y <= 1) return false;
      // the banner is on top where they meet
      const top = document.elementFromPoint((x + right) / 2, (y + bottom) / 2);
      return top !== null && banner.contains(top);
    };
    const bar = document.querySelector(header);
    if (bar && shown(bar)) {
      if (covered(bar)) bad.push(`${header} is under the banner`);
      for (const control of bar.querySelectorAll(controls)) {
        if (up && banner.contains(control)) continue;
        if (!shown(control)) continue;
        const box = control.getBoundingClientRect();
        if (box.width <= 1 && box.height <= 1) continue;
        if (covered(control)) bad.push(`${named(control)} is under the banner`);
      }
    }
    // a menu or a panel opened while the banner is up: none of its controls
    // is under it (#556: the Contents rows and the library menu's items were)
    for (const layer of document.querySelectorAll('.menu, .panel, .sheet, .mbox')) {
      if (!shown(layer)) continue;
      for (const control of layer.querySelectorAll(controls)) {
        if (!shown(control)) continue;
        const box = control.getBoundingClientRect();
        if (box.width <= 1 && box.height <= 1) continue;
        if (covered(control)) bad.push(`${named(control)} is under the banner`);
      }
    }
    // the library scrolls: the offer is looked at where a reader who
    // scrolls to it finds it (on a short window, at 48px a control, it is
    // below the fold)
    for (const id of ['library-empty', 'library-try-again']) {
      const offered = document.getElementById(id);
      if (!offered || !shown(offered)) continue;
      offered.scrollIntoView({ block: 'nearest' });
      if (covered(offered)) bad.push(`#${id} is under the banner`);
    }
    // the button must be the thing a press at its centre reaches
    const button = document.getElementById('library-try-again');
    if (button && shown(button)) {
      button.scrollIntoView({ block: 'nearest' });
      const box = button.getBoundingClientRect();
      const top = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2);
      if (!top || !button.contains(top)) bad.push(`Try again is under ${top ? (top.id || top.tagName) : 'nothing'}`);
    }
    return bad;
  }, header);
}

/** The least side of a touch target, in CSS px (quire#403): Material 3
    and Android's accessibility guidance say 48 dp; Apple's HIG says
    44 pt and WCAG 2.5.5 (AAA) 44 px, which 48 also meets */
export const TARGET_PX = 48;

/** Each visible control narrower or shorter than TARGET_PX, by its
    name and size. The book's own page (its links are inline targets,
    which WCAG leaves to the text they sit in) and inert or 1 px
    read-out-only elements are left out */
export async function targetsShort(page) {
  return page.evaluate(least => {
    const controls = 'button, select, textarea, input:not([type=hidden]):not([type=file]), [role=button], [role=menuitem], [role=tab], [role=switch], [role=slider], .linkout';
    const book = document.querySelector('[role=document]');
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const named = e => (e.getAttribute('aria-label') || e.textContent || e.id || e.tagName).trim().slice(0, 40);
    const short = [];
    for (const control of document.querySelectorAll(controls)) {
      if (book && book.contains(control)) continue;
      if (control.closest('[inert]')) continue;
      if (!shown(control)) continue;
      const box = control.getBoundingClientRect();
      if (box.width <= 1 && box.height <= 1) continue;
      if (box.width < least - 0.5 || box.height < least - 0.5) {
        short.push(`${named(control)} (${control.id || control.tagName}): ${Math.round(box.width)} x ${Math.round(box.height)}`);
      }
    }
    return short;
  }, TARGET_PX);
}

/** The box of each visible book menu button (the card's ⋮) as "w x h",
    to the pixel: the list and the grid give the same one (quire#495) */
export async function cardMoreBoxes(page) {
  return page.evaluate(() => [...document.querySelectorAll('.cmore')]
    .filter(e => e.checkVisibility() && e.getClientRects().length > 0)
    .map(e => { const b = e.getBoundingClientRect(); return `${Math.round(b.width)} x ${Math.round(b.height)}`; }));
}

/** The visible elements with text of their own whose background is a
    ground other than the one behind them, and that are neither a control
    nor a card (a box with a border, a radius or a shadow): a strip of one
    ground in another. Each is named with both colours */
export async function strayGrounds(page) {
  return page.evaluate(() => {
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const paint = e => {
      const m = getComputedStyle(e).backgroundColor.match(/rgba?\(([^)]+)\)/);
      if (!m) return null;
      const [r, g, b, a = 1] = m[1].split(/[ ,\/]+/).filter(Boolean).map(Number);
      return a > 0 ? `${r},${g},${b}` : null;
    };
    const control = e => !!e.closest('button,a,input,select,textarea,summary,label,[role=button],[role=menuitem],[role=menuitemradio],[role=tab],[role=switch],[role=slider]');
    const card = e => {
      const style = getComputedStyle(e);
      const edge = ['Top', 'Right', 'Bottom', 'Left'].some(side => parseFloat(style[`border${side}Width`]) > 0 && style[`border${side}Style`] !== 'none');
      return edge || parseFloat(style.borderTopLeftRadius) > 0 || style.boxShadow !== 'none';
    };
    const bad = [];
    for (const e of document.querySelectorAll('body *')) {
      if (!shown(e) || e.closest('#page,#page-turn,.caf')) continue;
      if (![...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim())) continue;
      const own = paint(e);
      if (!own) continue;
      let behind = null;
      for (let a = e.parentElement; a && !behind; a = a.parentElement) behind = paint(a);
      if (!behind || behind === own || control(e) || card(e)) continue;
      bad.push(`${e.id ? '#' + e.id : e.tagName.toLowerCase() + '.' + e.className}: rgb(${own}) on rgb(${behind})`);
    }
    return bad;
  });
}


/** Each visible row with a button that opens a screen (a chevron) whose
    button covers under 90% of the row's width or height (#380) */
export async function rowIsTarget(page) {
  return page.evaluate(() => {
    const bad = [];
    for (const row of document.querySelectorAll('.srow')) {
      if (!row.checkVisibility({ visibilityProperty: true }) || row.getClientRects().length === 0) continue;
      for (const button of row.querySelectorAll(':scope > button.chev')) {
        const r = row.getBoundingClientRect();
        const b = button.getBoundingClientRect();
        if (b.width < 0.9 * r.width || b.height < 0.9 * r.height) {
          bad.push(`${button.textContent.trim()}: ${Math.round(100 * b.width / r.width)}% of the row's width, ${Math.round(100 * b.height / r.height)}% of its height`);
        }
      }
    }
    return bad;
  });
}

/** A row that ends in a chevron must be drawn as one, and the chevron
    belongs to a control (#501, after #389 checked that chevron rows open
    screens): each visible `.chev` is a button or a link and draws its
    chevron, and the pointer says it is a control */
export async function looksActionable(page) {
  return page.evaluate(() => {
    const bad = [];
    const shown = e => e.checkVisibility({ visibilityProperty: true }) && e.getClientRects().length > 0;
    for (const element of document.querySelectorAll('.chev')) {
      if (!shown(element)) continue;
      const name = (element.textContent || element.id || element.tagName).trim().slice(0, 40);
      if (!['BUTTON', 'A'].includes(element.tagName)) bad.push(`${name}: a chevron on a ${element.tagName.toLowerCase()}, which is not a control`);
      const after = getComputedStyle(element, '::after').content;
      if (after === 'none' || after === 'normal' || after === '""') bad.push(`${name}: ends in a chevron that is not drawn`);
      if (getComputedStyle(element).cursor !== 'pointer') bad.push(`${name}: a chevron row whose pointer is not a control's`);
    }
    return bad;
  });
}

/** Each visible control that a visible toast is drawn over and that the reader cannot scroll clear of it: each box that
    scrolls it, the page too, is moved by what would bring the control just above the toast, then just below, and put back */
export async function toastClear(page) {
  return page.evaluate(() => {
    const toasts = [...document.querySelectorAll('.toast')].filter(t => t.checkVisibility({ visibilityProperty: true }) && t.getClientRects().length > 0);
    const bad = [];
    for (const toast of toasts) {
      const t = toast.getBoundingClientRect();
      const under = control => {
        const r = control.getBoundingClientRect();
        if (r.width === 0 || r.height === 0 || r.bottom < t.top || r.top > t.bottom || r.right < t.left || r.left > t.right) return false;
        const x = Math.min(Math.max(r.left + r.width / 2, t.left + 1), t.right - 1);
        const y = Math.min(Math.max(r.top + r.height / 2, t.top + 1), t.bottom - 1);
        if (x < r.left || x > r.right || y < r.top || y > r.bottom) return false;
        const stack = document.elementsFromPoint(x, y);
        return stack.length > 0 && toast.contains(stack[0]) && stack.includes(control);
      };
      // clear of the toast, and on the screen with nothing else over it
      const reached = control => {
        const r = control.getBoundingClientRect();
        const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
        return (r.bottom <= t.top || r.top >= t.bottom) && hit !== null && control.contains(hit);
      };
      const scrollsClear = control => {
        const r = control.getBoundingClientRect();
        for (let box = control.parentElement; box; box = box.parentElement) {
          const scrolled = box === document.scrollingElement || /auto|scroll/.test(getComputedStyle(box).overflowY);
          if (!scrolled || box.scrollHeight <= box.clientHeight) continue;
          const top = box.scrollTop;
          const clear = [Math.ceil(r.bottom - t.top), Math.floor(r.top - t.bottom)].some(by => {
            box.scrollTo({ top: top + by, behavior: 'instant' });
            return reached(control);
          });
          box.scrollTo({ top, behavior: 'instant' });
          if (clear) return true;
        }
        return false;
      };
      for (const control of document.querySelectorAll('button, a[href], select, input:not([type=hidden]), [role=button], [role=menuitem], [role=tab], [role=switch]')) {
        if (toast.contains(control) || !control.checkVisibility({ visibilityProperty: true }) || !under(control)) continue;
        if (!scrollsClear(control)) bad.push(`${(control.getAttribute('aria-label') || control.textContent || control.id).trim().slice(0, 40)} is under the toast`);
      }
    }
    return bad;
  });
}

/** Each visible fixed sheet that covers more than 60% of the window's
    area (a side sheet in a short window covers half of it) (the page keeps at least 40%; #379). Named with the share it
    covers */
export async function peekAbove(page) {
  return page.evaluate(() => {
    const bad = [];
    for (const sheet of document.querySelectorAll('.sheet')) {
      if (!sheet.checkVisibility({ visibilityProperty: true }) || sheet.getClientRects().length === 0) continue;
      const box = sheet.getBoundingClientRect();
      const covered = Math.max(0, Math.min(box.bottom, innerHeight) - Math.max(box.top, 0)) * Math.max(0, Math.min(box.right, innerWidth) - Math.max(box.left, 0)) / (innerHeight * innerWidth);
      if (covered > 0.6) bad.push(`${(sheet.getAttribute('aria-label') || sheet.id || 'sheet')} covers ${Math.round(covered * 100)}% of the window`);
    }
    return bad;
  });
}

/** On the screen shown: every visible element's gap (row or column) that
    is not a step of the spacing scale (#500: the stylesheet writes gaps
    only from the scale, and this holds the browser to it on every screen
    the walk reaches, not only sheets; the book's own page is left out),
    and, in a sheet, a tab whose padding is not one, or is under the least
    inset at a side (#379) */
export async function offScale(page) {
  return page.evaluate(() => {
    const scale = [0, 4, 8, 12, 16, 24];
    const least = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--space-inset'));
    const bad = [];
    const book = document.querySelector('[role=document]');
    const named = e => (e.getAttribute('aria-label') || e.id || e.className || e.tagName).toString().trim().slice(0, 40);
    for (const element of document.querySelectorAll('body *')) {
      if (book && book.contains(element)) continue;
      if (!element.checkVisibility({ visibilityProperty: true }) || element.getClientRects().length === 0) continue;
      const style = getComputedStyle(element);
      for (const property of ['rowGap', 'columnGap']) {
        const value = style[property] === 'normal' ? 0 : parseFloat(style[property]);
        if (!scale.includes(value)) bad.push(`${named(element)}: ${property} ${style[property]}`);
      }
      if (element.getAttribute('role') === 'tab' && element.closest('.sheet')) {
        for (const side of ['Top', 'Right', 'Bottom', 'Left']) {
          const value = parseFloat(style[`padding${side}`]);
          if (!scale.includes(value)) bad.push(`${named(element)}: padding-${side.toLowerCase()} ${value}px`);
          if ((side === 'Left' || side === 'Right') && value < least) bad.push(`${named(element)}: padding-${side.toLowerCase()} ${value}px under the least inset`);
        }
      }
    }
    return bad;
  });
}


/** Each control of a visible sheet that, scrolled to the middle of the
    sheet, still has something else at its centre (a sticky head or
    foot over it), or that cannot be scrolled into the sheet's view */
export async function sheetReach(page) {
  return page.evaluate(() => {
    const bad = [];
    const controls = 'button, a[href], select, input:not([type=hidden]):not([type=file]), [role=tab], [role=switch], [role=slider]';
    for (const sheet of document.querySelectorAll('.sheet')) {
      if (!sheet.checkVisibility({ visibilityProperty: true }) || sheet.getClientRects().length === 0) continue;
      const own = sheet.getBoundingClientRect();
      for (const control of sheet.querySelectorAll(controls)) {
        if (!control.checkVisibility({ visibilityProperty: true }) || control.closest('[inert]')) continue;
        if (control.getClientRects().length === 0 || control.getBoundingClientRect().width <= 1) continue;
        const sticky = control.closest('.shead, .sfoot');
        if (sticky) continue;
        const box = control.getBoundingClientRect();
        // the scrolling area is what the sticky head and foot leave (#1184)
        let areaTop = own.top, areaBottom = own.bottom;
        for (const held of sheet.querySelectorAll('.shead, .sfoot')) {
          if (getComputedStyle(held).position !== 'sticky') continue;
          const heldBox = held.getBoundingClientRect();
          if (heldBox.top + heldBox.height / 2 < own.top + own.height / 2) areaTop = Math.max(areaTop, heldBox.bottom);
          else areaBottom = Math.min(areaBottom, heldBox.top);
        }
        sheet.scrollTop += box.top + box.height / 2 - (areaTop + areaBottom) / 2;
        const now = control.getBoundingClientRect();
        const hit = document.elementFromPoint(now.left + now.width / 2, now.top + now.height / 2);
        if (!hit || !(hit === control || control.contains(hit))) {
          bad.push(`${(control.getAttribute('aria-label') || control.textContent || control.id).trim().slice(0, 40)} is covered by ${hit ? (hit.id || hit.className || hit.tagName) : 'nothing'}`);
        }
      }
      sheet.scrollTop = 0;
    }
    return bad;
  });
}

/** The switches whose description line is drawn, by the switch button's id,
    each with the reason (quire#592: the label carries the meaning, so a
    line under a switch is the exception, and one per group at most, as
    the group's footer). None today. */
export const SWITCH_NOTES_SHOWN = {};

/** The visible switches whose description is drawn as a line (a box
    wider or taller than the 1 px a clipped, read-out-only box has) and
    that SWITCH_NOTES_SHOWN does not name. Each is named */
export async function switchNotesShown(page, allowed = SWITCH_NOTES_SHOWN) {
  return page.evaluate(allowed => {
    const shown = e => e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getClientRects().length > 0;
    const bad = [];
    for (const button of document.querySelectorAll('button.switch')) {
      if (!shown(button) || button.id in allowed) continue;
      const note = document.getElementById(button.getAttribute('aria-describedby') || '');
      if (!note || !shown(note)) continue;
      const box = note.getBoundingClientRect();
      if (box.width > 1 || box.height > 1) bad.push(`${button.id}: "${note.textContent.trim().slice(0, 40)}" is drawn ${Math.round(box.width)} x ${Math.round(box.height)} px`);
    }
    return bad;
  }, allowed);
}

/** The switches (shown or not) whose aria-describedby names no element,
    or an element with no text. Each is named */
export async function switchNotesMissing(page) {
  return page.evaluate(() => {
    const bad = [];
    for (const button of document.querySelectorAll('button.switch')) {
      const target = button.getAttribute('aria-describedby');
      const note = target ? document.getElementById(target) : null;
      if (!note) bad.push(`${button.id}: aria-describedby ${target ? `"${target}" is not in the page` : 'is missing'}`);
      else if (!note.textContent.trim()) bad.push(`${button.id}: its description "${target}" has no text`);
    }
    return bad;
  });
}

/**
 * The answers of several checks above from one round trip to the page (keyword: fits-together):
 * each of them is one `page.evaluate`, and a round trip to the page costs the same whatever it asks
 * (5 ms measured with the runner idle, about 760 of them in one walk of the app's screens, and more
 * where the runner is busy), so the checks are first run against a page that only records the
 * function and argument each hands to `evaluate`, the recorded functions are run one after another
 * by one real `evaluate`, and each check is run again against a page that answers from that.
 * Each check sees the page as the one before it left it, as it did when the calls were separate.
 * Gives the answers in the order of `checks`.
 */
export async function evaluatedTogether(page, checks) {
  const recorded = [];
  const recorder = { evaluate: (fn, arg) => { recorded.push([fn, arg]); return Promise.resolve(undefined); } };
  for (const check of checks) await check(recorder);
  const calls = recorded.map(([fn, arg]) => `out.push(await (${fn})(${JSON.stringify(arg)}));`).join('\n');
  const answers = await page.evaluate(`(async () => { const out = [];\n${calls}\nreturn out; })()`);
  let next = 0;
  const replayer = { evaluate: () => Promise.resolve(answers[next++]) };
  const results = [];
  for (const check of checks) results.push(await check(replayer));
  return results;
}

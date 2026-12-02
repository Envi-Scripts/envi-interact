(() => {
  const layer = document.getElementById('ped-bubbles');
  const visible = new Map();
  const hex = /^#(?:[\da-f]{3}|[\da-f]{6}|[\da-f]{8})$/i;
  const emoji = /^(?:\p{Regional_Indicator}{2}|[#*0-9]\uFE0F?\u20E3|\p{Extended_Pictographic}(?:\uFE0F|\p{Emoji_Modifier}|[\u{E0020}-\u{E007F}])*(?:\u200D\p{Extended_Pictographic}(?:\uFE0F|\p{Emoji_Modifier})*)*)$/u;

  function createBubble(id) {
    const node = document.createElement('div');
    node.className = 'ped-bubble';
    node.dataset.id = id;
    const label = document.createElement('div');
    label.className = 'ped-bubble__label';
    label.dir = 'auto';
    node.append(label);
    layer.append(node);
    return { node, label };
  }

  function setColor(node, property, color) {
    if (typeof color === 'string' && hex.test(color)) node.style.setProperty(property, color);
    else node.style.removeProperty(property);
  }

  function updateContent(view, bubble) {
    const prev = view.data;
    if (prev && prev.text === bubble.text && prev.type === bubble.type &&
        prev.preset === bubble.preset && prev.fill === bubble.fill &&
        prev.border === bubble.border && prev.textColor === bubble.textColor) return;

    const text = String(bubble.text ?? '');
    view.label.textContent = text;
    view.node.dataset.type = bubble.type === 'thought' ? 'thought' : 'speech';
    view.node.dataset.preset = bubble.preset || 'default';
    view.node.classList.toggle('ped-bubble--reaction', emoji.test(text.trim()));
    setColor(view.node, '--bubble-fill', bubble.fill);
    setColor(view.node, '--bubble-border', bubble.border);
    setColor(view.node, '--bubble-text', bubble.textColor);
    view.width = view.node.offsetWidth;
    view.height = view.node.offsetHeight;
  }

  function clamp(value, min, max) {
    return Math.max(min, Math.min(value, max));
  }

  function position(view) {
    const { x = 0.5, y = 0.5, scale = 1 } = view.data;
    const anchorX = x * window.innerWidth;
    const anchorY = y * window.innerHeight;
    const width = view.width * scale;
    const height = view.height * scale;
    const inset = 8;
    const gap = 15 * scale;
    const below = anchorY < inset + height + gap;
    const left = clamp(anchorX - width / 2, inset, window.innerWidth - width - inset);
    const top = clamp(below ? anchorY + gap : anchorY - height - gap,
      inset, window.innerHeight - height - inset);
    const tailInset = Math.min(17, view.width / 2);
    const tail = clamp((anchorX - left) / scale, tailInset, view.width - tailInset);
    view.node.style.setProperty('--tail-x', `${tail}px`);
    view.node.classList.toggle('ped-bubble--below', below);
    view.node.style.transform = `translate3d(${left}px, ${top}px, 0) scale(${scale})`;
  }

  // Lua sends a snapshot of visible peds. An empty Lua table can arrive as {}.
  window.addEventListener('message', ({ data }) => {
    if (data?.action !== 'syncPedBubbles') return;
    const incoming = Array.isArray(data.bubbles) ? data.bubbles : [];
    const seen = new Set();
    for (const bubble of incoming) {
      const id = String(bubble.id);
      seen.add(id);
      let view = visible.get(id);
      if (!view) {
        view = createBubble(id);
        visible.set(id, view);
      }
      const previous = view.data;
      const oldWidth = view.width;
      const oldHeight = view.height;
      updateContent(view, bubble);
      view.data = bubble;
      if (!previous || previous.x !== bubble.x || previous.y !== bubble.y ||
          previous.scale !== bubble.scale || oldWidth !== view.width || oldHeight !== view.height) {
        position(view);
      }
    }
    for (const [id, view] of visible) {
      if (seen.has(id)) continue;
      view.node.remove();
      visible.delete(id);
    }
  });

  window.addEventListener('resize', () => {
    for (const view of visible.values()) {
      view.width = view.node.offsetWidth;
      view.height = view.node.offsetHeight;
      position(view);
    }
  });
})();

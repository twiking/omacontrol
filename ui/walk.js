.pragma library

// How a component finds what it was put inside. Rows and cards sit several
// layers down in a page, and nothing between knows about the window, so they
// ask upwards rather than have it passed through every group.

// The window. The walk ends at the page and not at the window itself — a
// window is not the visual parent of what it shows — so what it finds there
// is the `app` handle every page is loaded with.
function controller(item) {
  for (let node = item.parent; node; node = node.parent) {
    if (node.registerNavRow !== undefined) return node
    if (node.app !== undefined && node.app !== null
        && node.app.registerNavRow !== undefined) return node.app
  }
  return null
}

// The padding of the nearest card, which is how far a band or a rule reaches
// to touch its edges. Zero in a group with no card, and outside any group.
function pad(item) {
  for (let node = item.parent; node; node = node.parent)
    if (node.pad !== undefined) return node.pad
  return 0
}

// The heading the item sits under. Only a group answers `searchEmpty`; plenty
// of other things have a title.
function groupTitle(item) {
  for (let node = item.parent; node; node = node.parent)
    if (node.searchEmpty !== undefined) return String(node.title || "")
  return ""
}

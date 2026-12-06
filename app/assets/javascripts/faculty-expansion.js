(() => {
  "use strict";

  const rankings = document.querySelector("[data-university-rankings]");
  if (!rankings) return;

  let expanded = rankings.querySelector(".expanded");
  let pending;

  function expansionUrl(href, id) {
    const url = new URL(href);
    if (id) url.searchParams.set("expand", id);
    else url.searchParams.delete("expand");
    return url;
  }

  function syncNavigation() {
    const id = expanded?.dataset.universityId || "";
    document.querySelectorAll("[data-expansion-field]").forEach(field => { field.value = id; });
    document.querySelectorAll("[data-expansion-links] a[href]:not([data-saved-link])").forEach(link => {
      link.href = expansionUrl(link.href, id);
    });
  }

  function setOpen(row, open) {
    const panel = row.querySelector("[data-faculty-panel]");
    const link = row.querySelector("[data-faculty-link]");
    const button = row.querySelector(".faculty-toggle");
    const nextId = open ? "" : row.dataset.universityId;
    const label = open ? "Hide faculty" : "Show faculty";

    row.classList.toggle("expanded", open);
    panel.hidden = !open;
    link.setAttribute("aria-expanded", String(open));
    link.href = expansionUrl(link.href, nextId);
    button.setAttribute("aria-expanded", String(open));
    button.setAttribute("aria-label", label);
    button.title = label;
    button.querySelector(".sr-only").textContent = label;
    button.form.elements.namedItem("expand").value = nextId;
  }

  async function loadFaculty(row, panel) {
    const request = new AbortController();
    pending = request;
    const status = document.createElement("p");
    status.className = "faculty-message";
    status.setAttribute("role", "status");
    status.textContent = "Loading faculty…";
    panel.replaceChildren(status);
    try {
      const response = await fetch(row.dataset.facultyUrl, { signal: request.signal });
      if (!response.ok) throw new Error("Faculty list unavailable");
      const html = await response.text();
      if (!request.signal.aborted) {
        panel.innerHTML = html;
        panel.dispatchEvent(new Event("bookmarks:refresh", { bubbles: true }));
      }
    } catch (_) {
      if (!request.signal.aborted) status.textContent = "Couldn’t load faculty. Close and reopen to try again.";
    } finally {
      if (pending === request) pending = undefined;
    }
  }

  function show(row) {
    if (row === expanded) return;
    pending?.abort();
    if (expanded) setOpen(expanded, false);
    expanded = row;
    if (row) {
      setOpen(row, true);
      const panel = row.querySelector("[data-faculty-panel]");
      if (!panel.querySelector(".faculty-list")) loadFaculty(row, panel);
    }
    syncNavigation();
  }

  function toggle(control) {
    const row = control.closest("[data-university-id]");
    const next = row === expanded ? null : row;
    history.pushState(null, "", expansionUrl(location.href, next?.dataset.universityId));
    show(next);
  }

  rankings.addEventListener("click", event => {
    const link = event.target.closest("[data-faculty-link]");
    if (!link || event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    toggle(link);
  });

  rankings.addEventListener("submit", event => {
    if (!event.target.matches("[data-faculty-toggle]")) return;
    event.preventDefault();
    toggle(event.target);
  });

  window.addEventListener("popstate", () => {
    const id = new URL(location.href).searchParams.get("expand");
    const row = Array.from(rankings.children).find(candidate => candidate.dataset.universityId === id);
    show(row || null);
  });
})();

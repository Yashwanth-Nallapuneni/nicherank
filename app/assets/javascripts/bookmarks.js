(() => {
  "use strict";

  const section = document.querySelector("[data-bookmarks]");
  if (!section) return;

  const schoolKey = "nicherank.savedInstitutions.v1";
  const facultyKey = "nicherank.savedFaculty.v1";
  const paperKey = "nicherank.savedPapers.v1";
  const keys = { school: schoolKey, faculty: facultyKey, paper: paperKey };
  const savedLink = section.querySelector("[data-saved-link]");
  const status = section.querySelector("[data-bookmark-status]");
  const schools = section.querySelector("[data-saved-schools]");
  const faculty = section.querySelector("[data-saved-faculty]");
  const papers = section.querySelector("[data-saved-papers]");
  const closest = section.querySelector("[data-closest-faculty]");
  let closestRequest = 0;

  function announce(message) {
    status.textContent = message;
    status.hidden = false;
  }

  function readList(key) {
    const stored = window.localStorage.getItem(key);
    try {
      const parsed = JSON.parse(stored || "[]");
      return Array.isArray(parsed) ? parsed : [];
    } catch (_) {
      return [];
    }
  }

  function readSaved() {
    return {
      school: new Set(readList(schoolKey).filter(id => typeof id === "string" && /^I\d+$/.test(id))),
      faculty: new Map(readList(facultyKey)
        .filter(item => item && typeof item.id === "string" && /^\d+$/.test(item.id) &&
          typeof item.name === "string" && typeof item.school === "string")
        .map(item => [item.id, item])),
      paper: new Map(readList(paperKey)
        .filter(item => item && typeof item.id === "string" && /^\d+$/.test(item.id) &&
          typeof item.name === "string" && typeof item.year === "string" &&
          typeof item.url === "string" && /^https:\/\//.test(item.url))
        .map(item => [item.id, item]))
    };
  }

  // Saved papers, newest first: the papers someone marks as close to the research they want to do.
  function renderPapers(saved) {
    const template = papers.querySelector("template");
    const rows = Array.from(saved.paper.values())
      .sort((a, b) => b.year.localeCompare(a.year) || a.name.localeCompare(b.name))
      .map(item => {
        const row = template.content.firstElementChild.cloneNode(true);
        const link = row.querySelector("a");
        link.href = item.url;
        link.textContent = item.name;
        row.querySelector("p").textContent = item.year;
        Object.assign(row.querySelector("button").dataset,
          { saveId: item.id, saveName: item.name, saveYear: item.year, saveUrl: item.url });
        return row;
      });
    const list = papers.querySelector("ul");
    list.replaceChildren(...rows);
    list.hidden = rows.length === 0;
    papers.querySelector("[data-empty-papers]").hidden = rows.length > 0;
    papers.hidden = false;
    renderClosest(Array.from(saved.paper.keys()));
  }

  // Where the saved papers place this visitor among the faculty. Reloaded only when the saved papers change.
  function renderClosest(ids) {
    if (!closest) return;
    closest.hidden = ids.length === 0;
    const key = ids.slice().sort().join(",");
    if (ids.length === 0 || key === closest.dataset.loadedFor) return;

    closest.dataset.loadedFor = key;
    const list = closest.querySelector("[data-closest-faculty-list]");
    const request = ++closestRequest;
    const url = new URL(closest.dataset.path, window.location.origin);
    ids.forEach(id => url.searchParams.append("papers[]", id));
    fetch(url, { headers: { Accept: "text/html" } })
      .then(response => (response.ok ? response.text() : Promise.reject(response.status)))
      .then(html => {
        if (request !== closestRequest) return;
        list.innerHTML = html;
        list.dispatchEvent(new Event("bookmarks:refresh", { bubbles: true }));
      })
      .catch(() => {
        if (request !== closestRequest) return;
        list.textContent = "Closest faculty could not be loaded. Reload the page to try again.";
        delete closest.dataset.loadedFor;
      });
  }

  function renderShortlist(saved) {
    if (!schools) return;

    let visible = 0;
    schools.querySelectorAll("[data-saved-school-id]").forEach(row => {
      row.hidden = !saved.school.has(row.dataset.savedSchoolId);
      if (!row.hidden) visible += 1;
    });
    schools.querySelector("ul").hidden = visible === 0;
    schools.querySelector("[data-empty-schools]").hidden = visible > 0;

    const template = faculty.querySelector("template");
    const rows = Array.from(saved.faculty.values()).sort((a, b) => a.name.localeCompare(b.name)).map(item => {
      const row = template.content.firstElementChild.cloneNode(true);
      const link = row.querySelector("a");
      link.href = faculty.dataset.profilePath.replace(/0(?=\?)/, item.id);
      link.textContent = item.name;
      row.querySelector("p").textContent = item.school;
      Object.assign(row.querySelector("button").dataset, { saveId: item.id, saveName: item.name });
      return row;
    });
    const list = faculty.querySelector("ul");
    list.replaceChildren(...rows);
    list.hidden = rows.length === 0;
    faculty.querySelector("[data-empty-faculty]").hidden = rows.length > 0;
    schools.hidden = false;
    faculty.hidden = false;
    if (papers) renderPapers(saved);
  }

  function render(saved, scope = section) {
    if (scope === section) renderShortlist(saved);
    scope.querySelectorAll("[data-save-type]").forEach(button => {
      const { saveType, saveId, saveName } = button.dataset;
      const isSaved = saved[saveType].has(saveId);
      const action = isSaved ? "Unsave" : "Save";
      button.title = `${action} ${saveName}`;
      button.setAttribute("aria-label", button.title);
      button.setAttribute("aria-pressed", String(isSaved));
      button.hidden = false;
    });
    section.querySelector("[data-saved-count]").textContent = saved.school.size + saved.faculty.size + saved.paper.size;
    savedLink.hidden = false;
  }

  function refresh(scope = section) {
    try {
      render(readSaved(), scope);
    } catch (_) {
      announce("Browser storage is unavailable. Allow site storage to use Saved.");
    }
  }

  refresh();

  section.addEventListener("click", event => {
    const button = event.target.closest("[data-save-type]");
    if (!button) return;

    const { saveType, saveId, saveName, saveSchool, saveYear, saveUrl } = button.dataset;
    try {
      const saved = readSaved();
      const removing = saved[saveType].has(saveId);
      if (removing) saved[saveType].delete(saveId);
      else if (saveType === "school") saved.school.add(saveId);
      else if (saveType === "paper") saved.paper.set(saveId, { id: saveId, name: saveName, year: saveYear, url: saveUrl });
      else saved.faculty.set(saveId, { id: saveId, name: saveName, school: saveSchool });

      window.localStorage.setItem(keys[saveType], JSON.stringify(Array.from(saved[saveType].values())));
      render(saved);
      announce(removing ? `${saveName} removed from Saved.` : `${saveName} added to Saved.`);
      if (schools && removing) savedLink.focus();
    } catch (_) {
      announce("Browser storage is unavailable. Allow site storage to use Saved.");
    }
  });

  section.addEventListener("bookmarks:refresh", event => refresh(event.target));
  window.addEventListener("storage", event => {
    if (Object.values(keys).includes(event.key) || event.key === null) refresh();
  });
  window.addEventListener("pageshow", event => {
    if (event.persisted) refresh();
  });
})();

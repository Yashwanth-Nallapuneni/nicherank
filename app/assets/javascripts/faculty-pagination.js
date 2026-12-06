(() => {
  "use strict";

  let section = document.querySelector("[data-faculty-page]");
  if (!section) return;

  const status = document.querySelector("[data-faculty-page-status]");
  const pageParam = section.dataset.facultyPageParam || "topic_faculty_page";
  const fragment = section.dataset.facultyFragment || "faculty_in_papers";
  let pending;

  function syncLinks() {
    const page = section.dataset.facultyPage;
    const pageField = document.querySelector("[data-faculty-page-field]");
    if (pageField) pageField.value = page === "1" ? "" : page;

    const links = document.querySelectorAll("[data-faculty-page-link], [data-faculty-page-links] a, #faculty-matches h3 a");
    links.forEach(link => {
      const url = new URL(link.href);
      if (page === "1") url.searchParams.delete(pageParam);
      else url.searchParams.set(pageParam, page);
      link.href = url;
    });
  }

  async function loadPage(url, direction) {
    pending?.abort();
    const request = new AbortController();
    pending = request;
    section.setAttribute("aria-busy", "true");

    try {
      const fragmentUrl = new URL(url);
      fragmentUrl.searchParams.set("fragment", fragment);
      const response = await fetch(fragmentUrl, { signal: request.signal });
      if (!response.ok) throw new Error("Faculty page unavailable");

      const html = await response.text();
      if (request.signal.aborted) return;
      const replacement = new DOMParser().parseFromString(html, "text/html").getElementById(section.id);
      if (!replacement) throw new Error("Faculty page missing");

      section.replaceWith(replacement);
      section = replacement;
      section.dispatchEvent(new Event("bookmarks:refresh", { bubbles: true }));
      syncLinks();
      const label = section.querySelector("[data-faculty-page-label]");
      status.classList.add("sr-only");
      status.textContent = label ? `Matching faculty. ${label.textContent}.` : "No more matching faculty.";

      if (direction) {
        history.pushState(null, "", url);
        const control = section.querySelector(`[data-faculty-arrow="${direction}"]`) || section;
        control.focus({ preventScroll: true });
      }
    } catch (error) {
      if (request.signal.aborted) return;
      if (!direction) {
        window.location.reload();
        return;
      }
      status.classList.remove("sr-only");
      status.textContent = "Couldn’t load more faculty. Try the arrow again.";
      console.warn("Matching faculty request failed", error);
    } finally {
      if (pending === request) {
        section.removeAttribute("aria-busy");
        pending = undefined;
      }
    }
  }

  document.addEventListener("click", event => {
    const arrow = event.target.closest("[data-faculty-arrow]");
    if (!arrow || event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    loadPage(arrow.href, arrow.dataset.facultyArrow);
  });

  window.addEventListener("popstate", () => {
    const url = new URL(location.href);
    const page = url.searchParams.get(pageParam) || "1";
    if (page !== section.dataset.facultyPage) loadPage(url.href);
    else pending?.abort();
  });

  document.body.setAttribute("data-faculty-pagination-ready", "");
})();

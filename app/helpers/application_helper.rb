module ApplicationHelper
  def topic_paper_summary(papers)
    latest = papers.filter_map(&:year).max
    [pluralize(papers.size, "matching paper"), ("latest #{latest}" if latest)].compact.join(" · ")
  end

  ICON_PATHS = {
    chart: "M3 13h4v8H3z M10 7h4v14h-4z M17 2h4v19h-4z",
    search: "M21 21l-5-5 M18 10a8 8 0 1 1-16 0 8 8 0 0 1 16 0",
    bookmark: "M6 3h12v18l-6-4-6 4z",
    chevron: "M9 5l7 7-7 7",
    filters: "M3 6h5m4 0h9 M8 3v6 M3 12h11m4 0h3 M14 9v6 M3 18h5m4 0h9 M8 15v6",
    sort: "M5 3v18m-3-3 3 3 3-3 M11 5h10 M11 9h7 M11 13h4",
    globe: "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0 M3 12h18 M12 3c-5 5-5 13 0 18 M12 3c5 5 5 13 0 18",
    external_link: "M13 5h6v6 M19 5l-8 8 M19 13v5a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1h5"
  }.freeze

  def ui_icon(name)
    tag.svg(tag.path(d: ICON_PATHS.fetch(name)), viewBox: "0 0 24 24", class: "icon",
            fill: "none", stroke: "currentColor", "stroke-width": 1.7,
            "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": true)
  end

  def external_link_to(label, url, **options)
    options[:class] = class_names(options[:class], "external-link")
    aria = options.fetch(:aria, {})
    options[:aria] = aria.merge(describedby: token_list(aria[:describedby], "external-link-description"))
    link_to(safe_join([label, ui_icon(:external_link)]), url, options)
  end

  INSTITUTION_LOGOS = {
    "I74973139" => "cmu.png",
    "I63966007" => "mit.svg",
    "I157725225" => "illinois.svg",
    "I97018004" => "stanford.png",
    "I130701444" => "georgia-tech.svg",
    "I95457486" => "berkeley.svg",
    "I201448701" => "washington.svg",
    "I205783295" => "cornell.png",
    "I36258959" => "ucsd.png",
    "I27837315" => "michigan.svg",
    "I66946132" => "umd.png",
    "I12912129" => "northeastern.png",
    "I219193219" => "purdue.png",
    "I57206974" => "nyu.png",
    "I86519309" => "utexas.png",
    "I135310074" => "wisc.svg",
    "I20089843" => "princeton.png",
    "I79576946" => "upenn.ico",
    "I78577930" => "columbia.svg",
    "I161318765" => "ucla.svg",
    "I1174212" => "usc.png",
    "I40347166" => "uchicago.png",
    "I24603500" => "umass.png",
    "I204250578" => "uci.png",
    "I59553526" => "stonybrook.png",
    "I111979921" => "northwestern.png",
    "I103635307" => "ucr.png",
    "I51556381" => "virginia.svg",
    "I102322142" => "rutgers.ico",
    "I223532165" => "utah.png",
    "I170897317" => "duke.png",
    "I27804330" => "brown.png",
    "I111088046" => "bu.svg",
    "I63190737" => "buffalo.svg",
    "I136199984" => "harvard.png",
    "I145311948" => "jhu.png",
    "I130769515" => "psu.png",
    "I154570441" => "ucsb.svg",
    "I185103710" => "ucsc.png",
    "I39422238" => "uic.png",
    "I130238516" => "umn.png",
    "I859038795" => "vt.svg",
    "I162714631" => "gmu.svg",
    "I84218800" => "ucdavis.png",
    "I114027177" => "unc.png",
    "I74775410" => "rice.ico",
    "I91045830" => "tamu.png",
    "I32971472" => "yale.png",
    "I137902535" => "ncsu.svg",
    "I188538660" => "colorado.png",
    "I55732556" => "asu.png",
    "I52357470" => "osu.svg"
  }.freeze

  def institution_logo(university)
    if (filename = INSTITUTION_LOGOS[university.openalex_id])
      return image_tag("institutions/#{filename}", class: "school-mark school-mark--logo",
                       width: 36, height: 36, alt: "", decoding: "async")
    end

    name = university.short_name.presence || university.name
    letters = name.length <= 4 ? name : name.split.map(&:first).first(3).join
    tag.span(letters, class: "school-mark school-mark--blue", "aria-hidden": true)
  end

  def faculty_search_active? = controller_name == "researchers" || @faculty_back.present?

  def paper_source_url(paper)
    doi = paper.doi.to_s.strip.sub(%r{\A(?:https?://(?:dx\.)?doi\.org/|doi:\s*)}i, "")
    return "https://openalex.org/#{paper.openalex_id}" unless doi.match?(%r{\A10\.\d+/\S+\z})

    path = doi.split("/", -1).map { |segment| ERB::Util.url_encode(URI::DEFAULT_PARSER.unescape(segment)) }.join("/")
    "https://doi.org/#{path}"
  end

  def school_rankings_path(university, filters: @filters.to_params)
    root_path(filters.merge(school: university.id, anchor: dom_id(university, :ranking)))
  end

  def topic_school_anchor(school_id) = "topic_school_university_#{school_id}"

  def faculty_navigation_params
    @filters.to_params.merge(view: ("saved" if @saved_view), q: @query.presence, research_query: @research_query).compact
  end

  def search_school_options
    selected = @search_school&.id
    options = if @close_topic_schools
                groups = {
                  "Close topic matches" => @close_topic_schools,
                  "Broader paper matches" => @search_schools - @close_topic_schools
                }.reject { |_, schools| schools.empty? }
                grouped_options_for_select(groups.transform_values { |schools| schools.map { |school| [school.name, school.id] } }, selected)
              else
                options_from_collection_for_select(@search_schools, :id, :name, selected)
              end
    safe_join([options_for_select([["All schools", ""]], selected.to_s), options])
  end

  def search_navigation_params
    faculty_navigation_params.merge(search_school: @search_school&.id,
                                    topic_faculty_page: (@faculty_in_papers.number if @faculty_in_papers&.number.to_i > 1),
                                    topic_school_page: (@topic_school_page if @topic_school_page.to_i > 1),
                                    expand: (@expanded if @expanded.positive?),
                                    sort: (@sort if @sort != "relevance")).compact
  end

  def profile_page_params
    @profile_context.merge(related_faculty_page: (@related_faculty_page if @related_faculty_page > 1)).compact
  end

  def publication_page_params
    profile_page_params.merge(publication_filters: @publication_filter_params.presence).compact
  end

  def publication_author_params(paper)
    profile_page_params.merge(publication_origin: {
      professor_id: @professor.id,
      paper_id: paper.id,
      scope: (@ranking_publications ? "ranking" : "all"),
      filters: @publication_filter_params.presence
    }.compact)
  end

  def publication_return_path
    publications_professor_path(@publication_origin.fetch(:professor_id), profile_page_params.except(:publication_origin).merge(
      publication_scope: @publication_origin.fetch(:scope),
      publication_filters: @publication_origin[:filters],
      anchor: "publication_paper_#{@publication_origin.fetch(:paper_id)}"
    ).compact)
  end

  def ranking_navigation_params
    return @back.except(:expand, :view, :q, :sort, :page, :search_school, :research_query, :topic_faculty_page, :topic_school_page) if @back
    @filters.to_params.merge(expand: (@expanded if @expanded.to_i.positive?)).compact
  end
end

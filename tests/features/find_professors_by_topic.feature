# Topic ranking groups matching faculty by university. Each school's faculty are ordered by their work on the query.
Feature: Find professors working on a research topic
  Background:
    Given the following papers by professors are stored with embeddings:
      | title                                | concept | professor        | university             |
      | Imitation learning from human video  | 0       | Alice Researcher | Northbridge University |
      | One-shot imitation for manipulators  | 0       | Alice Researcher | Northbridge University |
      | Learning from kinesthetic teaching   | 0       | Bob Newcomer     | Southfield University  |
      | Query optimization for column stores | 2       | Carol Systems    | Southfield University  |
    And the embedding service places "teaching robots by showing them" at concept 0
    And I am viewing worldwide rankings for all areas from 2024 through 2024

  # Story 14: As a student, I want to compare schools by how many faculty work on my topic and see their papers.
  @story_14
  Scenario: Compare schools by the number of matching faculty
    Given "Carol Systems" from "Southfield University" is also an author of "Learning from kinesthetic teaching"
    When I search for "teaching robots by showing them"
    Then I should see "Schools by matching faculty"
    And "Southfield University" should be the first school by matching faculty
    And I should see "2 matching faculty members"

  @story_14
  Scenario: Rank only one school's faculty
    When I search for "teaching robots by showing them"
    And I open the matching faculty at "Southfield University"
    Then "Bob Newcomer" should be the top professor for the topic
    When I follow "Back to schools"
    Then I should see "Schools by matching faculty"
    And I should see "Showing 1–2 of 2 matching schools"

  @story_14
  Scenario: A search unrelated to research lists faculty from the matching papers instead
    Given the reranker finds nothing relevant
    When I search for "teaching robots by showing them"
    Then I should see "No close topic match."
    And I should see "Faculty in broader paper matches"
    And I should not see "Schools by matching faculty"

  @story_14
  Scenario: School results are still available when the reranker is unavailable
    Given the reranker is unavailable
    When I search for "teaching robots by showing them"
    Then "Northbridge University" should be the first school by matching faculty

  # Story 16: As a student, I want to see professors with similar research, so that I can widen my shortlist.
  @story_16
  Scenario: See professors with similar research and their papers on my topic
    Given professor research profiles are up to date
    When I search for "teaching robots by showing them"
    And I open the matching faculty at "Northbridge University"
    Then I should see "2 matching papers · latest 2024"
    When I open "Alice Researcher" from the matching faculty
    Then I should see "Papers on “teaching robots by showing them”"
    And I should see "2 matching papers · latest 2024"
    And I should not see "Recent publications"
    When I follow "Similar faculty"
    Then I should see "Professors with similar research"
    And "Bob Newcomer" should be the most similar professor
    When I follow "Back to profile"
    Then I should see "Papers on “teaching robots by showing them”"

  Scenario: Discover a professor's collaborators from a name search
    Given "Carol Systems" from "Southfield University" is also an author of "Imitation learning from human video"
    When I search for "Alice Researcher"
    Then I should see "Researchers similar to Alice Researcher"
    And "Carol Systems" should be the top professor for the topic
    And I should see "Coauthored 1 paper"
    And "Imitation learning from human video" should list "Alice Researcher" and "Carol Systems" as faculty authors
    When I open "Alice Researcher" from the faculty matches
    Then "Carol Systems" should be the most similar professor

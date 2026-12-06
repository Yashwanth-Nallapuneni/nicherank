# Topic ranking: the faculty cards of a search are ordered by how much of each professor's work is about
# the query (Voyage embeddings + reranker), with universities ranked the same way.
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

  # Story 14: As a student, I want professors ranked by how much of their work is about my topic,
  # so that I can find the right advisor even when papers use different words.
  @story_14
  Scenario: Rank faculty and universities for a topic
    When I search for "teaching robots by showing them"
    Then I should see "Faculty working on this topic"
    And "Alice Researcher" should be the top professor for the topic
    And "Northbridge University" should be the strongest university for the topic
    And I should see "2 matching papers · latest 2024"

  @story_14
  Scenario: Rank only one school's faculty
    When I search for "teaching robots by showing them"
    And I open the matching faculty at "Southfield University"
    Then "Bob Newcomer" should be the top professor for the topic

  @story_14
  Scenario: A search unrelated to research lists faculty from the matching papers instead
    Given the reranker finds nothing relevant
    When I search for "teaching robots by showing them"
    Then I should see "Faculty in matching papers"
    And I should not see "Schools with matching research"

  @story_14
  Scenario: Faculty are still ranked when the reranker is unavailable
    Given the reranker is unavailable
    When I search for "teaching robots by showing them"
    Then "Alice Researcher" should be the top professor for the topic

  # Story 16: As a student, I want to see professors with similar research, so that I can widen my shortlist.
  @story_16
  Scenario: See professors with similar research and their papers on my topic
    Given professor research profiles are up to date
    When I search for "teaching robots by showing them"
    And I open "Alice Researcher" from the matching faculty
    Then I should see "Papers on “teaching robots by showing them”"
    And I should see "2 matching papers · latest 2024"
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
    When I follow "Alice Researcher"
    Then "Carol Systems" should be the most similar professor

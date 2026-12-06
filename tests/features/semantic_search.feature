Feature: Search papers by topic
  As a student exploring a research topic
  I want one search that finds papers by keywords and meaning
  So that I can find relevant work even when authors use different terms

  Background:
    Given the following universities and professors exist:
      | university             | professor        |
      | Northbridge University | Alice Researcher |
    And the following papers are stored with embeddings:
      | title                               | concept |
      | Imitation learning from human video | 0       |
      | Query optimization for column stores | 2      |
    And I am viewing worldwide rankings for all areas from 2024 through 2024

  @story_13
  Scenario: One search finds keyword matches and papers that describe the topic in different words
    Given the following qualifying papers are stored:
      | title                                       | year | venue   | professor        |
      | Teaching robots by showing them simulations | 2024 | NeurIPS | Alice Researcher |
    And the embedding service places "teaching robots by showing them" at concept 0
    Then I should not see "Search by"
    When I search for "teaching robots by showing them"
    Then "Imitation learning from human video" should be the first search result
    And "Teaching robots by showing them simulations" should appear once in the results

  @story_13
  Scenario: Fall back to keyword search when the embedding service is down
    Given the embedding service is down
    When I search for "query optimization"
    Then I should see "Search by meaning is unavailable right now"
    And I should see exactly one result for "Query optimization for column stores"

  @story_13
  Scenario: A paper stored as a preprint and a published version appears once
    Given "Imitation learning from human video" is also stored as a 2023 preprint
    And I am viewing worldwide rankings for all areas from 2023 through 2024
    And the embedding service places "teaching robots by showing them" at concept 0
    When I search for "teaching robots by showing them"
    Then "Imitation learning from human video" should appear once in the results
    And I should see "Also listed as preprint (2023)"

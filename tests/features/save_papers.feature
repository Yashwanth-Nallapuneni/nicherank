@javascript
Feature: Save papers
  As a prospective graduate student narrowing down my research niche
  I want to mark the papers closest to the research I want to do and keep them between visits
  So that I can build up a picture of my niche over several sessions.

  Background:
    Given the following universities and professors exist:
      | university             | professor        |
      | Northbridge University | Alice Researcher |
      | Lakeside University    | Ben Researcher   |
    And the following qualifying papers are stored:
      | title          | professor        | year | venue   |
      | Neural methods | Alice Researcher | 2022 | NeurIPS |
      | Neural models  | Alice Researcher | 2024 | NeurIPS |
      | Query planning | Ben Researcher   | 2023 | SIGMOD  |
    And I am viewing worldwide rankings for all areas from 2022 through 2024

  Scenario: Mark papers from search results and find them again after a reload
    When I search for "neural"
    And I save the paper "Neural methods"
    And I save the paper "Neural models"
    Then the saved institution count should be 2
    And the paper "Neural methods" should be marked as saved
    When I open my saved institutions
    Then my saved papers should be "Neural models" and "Neural methods" in that order
    When I reload the bookmarks page
    Then my saved papers should be "Neural models" and "Neural methods" in that order
    When I unsave the paper "Neural models"
    Then my saved papers should be "Neural methods"
    And the saved institution count should be 1

  Scenario: Mark a paper from a professor's publications
    When I search for "neural"
    And I open "Alice Researcher" from the paper "Neural models"
    And I save the paper "Neural models"
    And I open my saved institutions
    Then my saved papers should be "Neural models"

  Scenario: See which faculty are closest to the papers I saved
    Given the following papers by professors are stored with embeddings:
      | title                                | concept | professor        | university             |
      | Imitation learning from human video  | 0       | Alice Researcher | Northbridge University |
      | Learning from kinesthetic teaching   | 0       | Bob Newcomer     | Southfield University  |
      | Query optimization for column stores | 2       | Carol Systems    | Southfield University  |
    And professor research profiles are up to date
    When I search for "imitation"
    And I save the paper "Imitation learning from human video"
    And I open my saved institutions
    Then the faculty closest to my saved papers should be "Alice Researcher, Bob Newcomer, Carol Systems"
    When I save "Bob Newcomer" from the closest faculty
    Then the saved institution count should be 2
    When I unsave the paper "Imitation learning from human video"
    Then I should not see the faculty closest to my saved papers

@javascript
Feature: Save schools and faculty
  As a prospective graduate student
  I want to bookmark schools and faculty and revisit my saved list
  So that I can keep track of programs and potential advisors.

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

  Scenario: Save an institution and revisit it after a reload
    Given I am browsing on a narrow screen
    Then the institution controls should fit on screen
    When I save "Northbridge University"
    Then the saved institution count should be 1
    When I open my saved institutions
    Then my visible saved institutions should be "Northbridge University"
    And the institution controls should fit on screen
    When I reload the bookmarks page
    Then my visible saved institutions should be "Northbridge University"
    And "Northbridge University" should be marked as saved
    When I return to all institution rankings
    Then "Northbridge University" should be marked as saved
    And the saved institution count should be 1
    When I unsave "Northbridge University"
    And I go back to the previous bookmarks page
    Then my saved list should have no visible institutions
    And the saved institution count should be 0

  Scenario: Remove a saved institution without changing other bookmarks
    When I save "Northbridge University"
    And I save "Lakeside University"
    Then the saved institution count should be 2
    When I open my saved institutions
    And I unsave "Northbridge University"
    Then my visible saved institutions should be "Lakeside University"
    And the saved institution count should be 1
    When I unsave "Lakeside University"
    Then I should see "No saved schools yet. Save a school from Rankings or topic results."
    And my saved list should have no visible institutions
    And the saved institution count should be 0
    When I reload the bookmarks page
    Then my saved list should have no visible institutions

  Scenario: Keep the shortlist available while exploring different ranking filters
    When I save "Northbridge University"
    And I select only "Databases" and update the rankings
    And I open my saved institutions
    Then my visible saved institutions should be "Northbridge University"
    And "Northbridge University" should be marked as saved

  Scenario: Save a professor from search and reopen their profile from Saved
    When I search for "Alice Researcher"
    And I press "Save Alice Researcher"
    And I open my saved institutions
    Then the saved institution count should be 1
    When I reload the bookmarks page
    And I follow "Alice Researcher"
    Then I should see the professor profile for "Alice Researcher"
    When I follow "Back to Saved"
    And I press "Unsave Alice Researcher"
    Then the saved institution count should be 0
    And I should see "No saved faculty yet"

  Scenario: Explain storage failures without pretending an institution was saved
    Given this browser refuses to store bookmarks
    When I save "Northbridge University"
    Then I should see "Browser storage is unavailable. Allow site storage to use Saved."
    And the saved institution count should be 0
    And "Northbridge University" should not be marked as saved

  Scenario: Reflect changes made in another browser tab
    When I save "Northbridge University"
    And I open my saved institutions
    And I remove the saved institution in another tab
    Then my saved list should have no visible institutions
    And the saved institution count should be 0

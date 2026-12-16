# Server-side helpers for the Saved page. The saved lists themselves stay in the visitor's browser,
# so the page sends the ids it needs.
class SavedController < ApplicationController
  # The faculty closest to the papers someone saved, as an HTML fragment for the Saved page.
  def closest_faculty
    ids = Array(params[:papers]).grep(String).grep(/\A\d{1,18}\z/).map(&:to_i).uniq
    @professors = ProfessorEmbedding.closest_to_papers(ids).to_a
    render partial: "closest_faculty"
  end
end

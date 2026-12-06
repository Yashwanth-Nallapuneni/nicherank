Rails.application.routes.draw do
  root "rankings#index"
  get "universities/:id/faculty", to: "rankings#faculty", as: :university_faculty
  get "faculty", to: "researchers#index", as: :faculty
  resources :professors, only: :show
  get "up" => "rails/health#show", as: :rails_health_check
end

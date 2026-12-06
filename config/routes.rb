Rails.application.routes.draw do
  root "rankings#index"
  get "universities/:id/faculty", to: "rankings#faculty", as: :university_faculty
  get "faculty", to: "researchers#index", as: :faculty
  resources :professors, only: :show do
    member do
      get :similar_faculty, path: "similar-faculty"
      get :publications
    end
  end
  get "up" => "rails/health#show", as: :rails_health_check
end

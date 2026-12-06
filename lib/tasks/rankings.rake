namespace :rankings do
  desc "Build or refresh the precomputed university ranking scores"
  task precompute: :environment do
    connection = ActiveRecord::Base.connection
    connection.transaction do
      connection.execute(Rails.root.join("db/university_ranking_credits.sql").read)
    end
    puts "university ranking credits are ready"
  end
end

namespace :rankings do
  desc "Build or refresh the precomputed university ranking scores"
  task precompute: :environment do
    connection = ActiveRecord::Base.connection
    connection.transaction do
      connection.execute(Rails.root.join("db/university_ranking_credits.sql").read)
    end
    puts "university ranking credits are ready"
  rescue ActiveRecord::LockWaitTimeout
    abort "Ranking data is busy. Rerun bin/rails rankings:precompute after the current writes or refresh finish."
  end
end

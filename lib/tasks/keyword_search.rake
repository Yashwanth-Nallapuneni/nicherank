namespace :keyword_search do
  desc "Install and backfill the synchronized keyword search table"
  task install: :environment do
    connection = ActiveRecord::Base.connection
    connection.transaction do
      connection.execute(Rails.root.join("db/paper_keyword_search.sql").read)
    end
    puts "paper_keyword_search is ready"
  end
end

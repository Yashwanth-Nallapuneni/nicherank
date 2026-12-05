# Per-request values that models need but cannot get from the request. Reset after every request.
class Current < ActiveSupport::CurrentAttributes
  attribute :visitor_ip # set in ApplicationController; nil outside web requests (console, rake)
end

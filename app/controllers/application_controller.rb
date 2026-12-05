class ApplicationController < ActionController::Base
  before_action { Current.visitor_ip = request.remote_ip } # used by VoyageQuota
end

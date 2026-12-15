# frozen_string_literal: true

module BandcampDlRb
  # Bandcamp documents none of the pagedata blob on a profile page, so the parts
  # Client#get_collection dereferences are checked once, up front, rather than
  # crashing on a nil further down.
  module ProfilePage
    # Why +pagedata+ cannot be used, or nil when it can.
    def self.problem(pagedata, username)
      if pagedata.is_a?(Hash) && !pagedata.key?('collection_count')
        "No collection info found. Is '#{username}' your correct Bandcamp username?"
      elsif !readable?(pagedata)
        "Could not read collection data for '#{username}'; " \
          "the profile may be private or Bandcamp's page format may have changed."
      end
    end

    def self.readable?(pagedata)
      return false unless pagedata.is_a?(Hash)

      fan_data, item_cache, collection_data = pagedata.values_at('fan_data', 'item_cache', 'collection_data')
      return false unless [fan_data, item_cache, collection_data].all?(Hash)

      !fan_data['fan_id'].nil? && item_cache['collection'].is_a?(Hash)
    end
    private_class_method :readable?
  end
end

module JSONAPI
  VERSION      = {{ `shards version #{__DIR__}`.chomp.stringify }}
  MEDIA_TYPE   = "application/vnd.api+json"
  SPEC_VERSION = "1.1"
end

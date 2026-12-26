# frozen_string_literal: true

# Loads the core plugins located in lib/plugins.
#
# Each plugin's init.rb is required by name rather than evaluated with
# eval and binding from a glob, for the Spinel build: Spinel compiles
# neither eval nor binding, and resolves only literal require paths.
require_relative '../../lib/plugins/acts_as_activity_provider/init'
require_relative '../../lib/plugins/acts_as_attachable/init'
require_relative '../../lib/plugins/acts_as_customizable/init'
require_relative '../../lib/plugins/acts_as_event/init'
require_relative '../../lib/plugins/acts_as_searchable/init'
require_relative '../../lib/plugins/acts_as_tree/init'
require_relative '../../lib/plugins/acts_as_watchable/init'
require_relative '../../lib/plugins/gravatar/init'

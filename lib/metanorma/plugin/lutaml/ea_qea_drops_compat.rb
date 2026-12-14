# frozen_string_literal: true

require "ea/qea"

# Completes the drop surface of the Ea-native QEA lazy document
# (lutaml/ea#278) for the datamodel-description macros, which read more
# of a model than the klass-table drops the facade was built for. Each
# piece retires on its own: the guards skip it once a released ea
# defines the read itself.
#
# - LazyPackage#children_packages: the entity and diagram dictionaries
#   and the `packages:` selection walk every package below the one they
#   are at, the read Lutaml::Uml::Package answers with the receiver's
#   whole subtree. The lazy package only offered its direct children.
# - RootModelFacade#extension: model anchors register the ids the
#   Sparx xmi:Extension block declares as stubs. A .qea database has no
#   such block, so there is nothing to register.
module Ea
  module Qea
    module LazyDrops
      class LazyPackage
        unless method_defined?(:children_packages)
          # Every package below this one, the shape
          # Lutaml::Uml::Package#children_packages offers.
          def children_packages
            packages.map do |pkg|
              [pkg, pkg.packages, pkg.packages.map(&:children_packages)]
            end.flatten.uniq
          end
        end
      end

      class RootModelFacade
        unless method_defined?(:extension)
          # A .qea source carries no Sparx xmi:Extension block.
          def extension; end
        end
      end
    end
  end
end

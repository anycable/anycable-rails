# frozen_string_literal: true

module AnyCable
  module Rails
    module ObjectSerializer
      module_function

      # Serialize via GlobalID if available
      def serialize(obj)
        if (obj.is_a?(String) || obj.is_a?(Symbol)) && GlobalID.parse(obj.to_s)
          raise ArgumentError, "Cannot serialize a string that is a Global ID"
        end

        obj.try(:to_gid_param)
      end

      # Deserialize from GlobalID
      def deserialize(str)
        GlobalID::Locator.locate(str)
      end
    end
  end
end

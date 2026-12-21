# frozen_string_literal: true

require "spec_helper"

describe AnyCable::Rails::ObjectSerializer do
  describe "#deserialize" do
    specify "primitive value", :aggregate_failures do
      expect(described_class.deserialize(1)).to be_nil
      expect(described_class.deserialize("1")).to be_nil
      expect(described_class.deserialize(true)).to be_nil
    end

    specify "global id" do
      user = User.create!(name: "Des")
      expect(described_class.deserialize(user.to_gid_param)).to eq user
    end
  end

  describe "#serialize" do
    specify "primitive value" do
      expect(described_class.serialize(1)).to be_nil
      expect(described_class.serialize("1")).to be_nil
      expect(described_class.serialize(true)).to be_nil
    end

    specify "global id" do
      user = User.create!(name: "Des")
      expect(described_class.serialize(user)).to eq user.to_gid_param
    end

    specify "rejects strings and symbols that can be parsed as global ids" do
      user = User.new(id: 123)
      values = [user.to_gid.to_s, user.to_gid_param, user.to_gid.to_s.to_sym, user.to_gid_param.to_sym]

      values.each do |value|
        expect { described_class.serialize(value) }
          .to raise_error(ArgumentError, "Cannot serialize a string that is a Global ID")
      end
    end

    specify "rejects global id strings in nested values" do
      user = User.new(id: 123)

      expect { AnyCable::Serializer.serialize({values: ["ordinary string", user.to_gid_param]}) }
        .to raise_error(ArgumentError, "Cannot serialize a string that is a Global ID")
    end

    specify "preserves ordinary strings and symbols" do
      values = ["hello", "gid://invalid", :hello]
      expect(AnyCable::Serializer.serialize(values)).to eq values
    end
  end
end

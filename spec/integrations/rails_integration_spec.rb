# frozen_string_literal: true

require "spec_helper"
require "action_controller/test_case"

describe "rails integration" do
  context "no built-in ActionCable" do
    include ActionDispatch::Integration::Runner
    include ActionDispatch::IntegrationTest::Behavior

    # Delegates to `Rails.application`.
    def app
      ::Rails.application
    end

    it "responds with not found" do
      get "/cable"
      expect(response.code).to eq "404"
    end
  end

  context "has embedded HTTP RPC server" do
    include ActionDispatch::Integration::Runner
    include ActionDispatch::IntegrationTest::Behavior

    # Delegates to `Rails.application`.
    def app
      ::Rails.application
    end

    specify do
      post "/_anycable/connect"
      expect(response.code).to eq "422"
      expect(response.body).to eq "Empty request body"
    end

    it "connects a user over HTTP RPC" do
      user = User.create!(name: "john", secret: "123")
      env = {url: "http://example.io/cable?token=123", headers: {"Cookie" => "username=john"}}

      post "/_anycable/connect", params: {env: env}, as: :json

      expect(response.code).to eq "200"
      result = AnyCable::ConnectionResponse.decode_json(response.body)
      expect(result).to be_success
      expect(JSON.parse(result.identifiers)).to include("current_user" => user.to_gid_param)
    end
  end

  it "assigns connection factory" do
    expect(AnyCable.connection_factory).to be_an_instance_of(AnyCable::Rails::ConnectionFactory)
  end

  it "assigns Action Cable url" do
    # see dummy/config/anycable.yml
    actual = ActionCable.server.config.url
    expect(actual).to eq("ws://local.test/cable")
  end

  context "integrates with error reporter", skip: (::Rails.version.to_f < 7.0) do
    include_context "rpc_command"

    let(:channel_class) { "TestChannel" }
    let(:command) { "message" }
    let(:data) { {action: "fail"} }

    it "notifies Rails reporter on exception" do
      response = handler.handle(:command, request)
      expect(response).to be_error

      last_reported_error, handled, context = TestErrorSubscriber.errors.last

      expect(last_reported_error).to be_a(NoMethodError)
      expect(handled).to be false
      expect(context[:method]).to eq(:command)
      expect(context[:payload]).to be_a(Hash)
    end
  end

  context "database pool check" do
    before { allow(Kernel).to receive(:warn) }

    specify do
      next unless AnyCable.config.respond_to?(:rpc_pool_size)

      AnyCable.server_callbacks.last.call
      expect(Kernel).to have_received(:warn).with(/is greater than DB pool size/)
    end
  end
end

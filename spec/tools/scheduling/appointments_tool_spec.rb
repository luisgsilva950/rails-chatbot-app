require "rails_helper"

RSpec.describe Scheduling::AppointmentsTool do
  subject(:tool) { described_class.new }

  let(:day) { Time.zone.local(2026, 5, 3, 10) }
  let(:period) { { start_date: "2026-05-03", end_date: "2026-05-03" } }

  it "defaults to upcoming booked appointments, not past or completed work" do
    travel_to(day) do
      create(:appointment, scheduled_at: day - 1.minute)
      booked = create(:appointment, scheduled_at: day + 1.hour, status: "in_progress")
      completed = create(:appointment, scheduled_at: day + 2.hours, status: "completed")

      expect(tool.execute.fetch(:rows)).to contain_exactly(a_hash_including(
        id: booked.id, status: "in_progress", service: booked.service_type.name, total_brl: 89.0
      ))
      expect(tool.execute(status: "completed").fetch(:rows).pluck(:id)).to eq([ completed.id ])
    end
  end

  it "filters a period and pages a stable ordered list including tied times" do
    create(:appointment, scheduled_at: day - 1.day)
    first = create(:appointment, scheduled_at: day, status: "completed")
    second = create(:appointment, scheduled_at: day, status: "completed")
    earlier = create(:appointment, scheduled_at: day.beginning_of_day, status: "completed")
    create(:appointment, scheduled_at: day.end_of_day, status: "scheduled")
    create(:appointment, scheduled_at: day.tomorrow.beginning_of_day, status: "completed")

    args = period.merge(status: "completed", limit: 2)
    page = tool.execute(**args)
    expect(page.fetch(:rows).pluck(:id)).to eq([ earlier.id, first.id ])
    expect(page.fetch(:next_page)).to eq(2)
    last = tool.execute(**args, page: page.fetch(:next_page))
    expect(last.fetch(:rows).pluck(:id)).to eq([ second.id ])
    expect(last.fetch(:next_page)).to be_nil
    expect(tool.execute(**args, page: 3)).to eq(rows: [], next_page: nil)
  end

  it "summarizes all matching rows even when the detailed list is capped" do
    first = create(:appointment, scheduled_at: day, status: "scheduled", total_cents: 1_000)
    shared = { customer: first.customer, vehicle: first.vehicle, service_type: first.service_type, employee: nil }
    create_list(:appointment, 50, **shared, scheduled_at: day, status: "in_progress", total_cents: 1_100)
    create(:appointment, **shared, scheduled_at: day, status: "completed", total_cents: 2_000)
    page = tool.execute(**period, limit: 100)
    expect(page.fetch(:rows).size).to eq(50)
    expect(page.fetch(:next_page)).to eq(2)
    summary = tool.execute(**period, mode: "daily_summary", page: 2, limit: 1)
    expect(summary).to eq(start_date: "2026-05-03", end_date: "2026-05-03", days: [
      { date: "2026-05-03", completed_count: 1, completed_brl: 20, booked_count: 51, booked_brl: 560 }
    ])
    expect(tool.execute(**period, mode: "daily_summary", status: "completed").fetch(:days)).to eq([
      { date: "2026-05-03", completed_count: 1, completed_brl: 20, booked_count: 0, booked_brl: 0 }
    ])
  end

  it "reports invalid filters without silently changing the requested period" do
    expect(tool.execute(mode: "other")).to eq(error: "Choose list or daily_summary.")
    expect(tool.execute(page: 0)).to eq(error: "Choose a positive page number.")
    expect(tool.execute(mode: "daily_summary")).to eq(error: "Provide both start_date and end_date.")
    expect(tool.execute(start_date: "2026-05-01")).to eq(error: "Provide both start_date and end_date.")
    expect(tool.execute(**period.merge(start_date: "tomorrow"))).to eq(error: "Invalid date. Use YYYY-MM-DD.")
    expect(tool.execute(**period.merge(start_date: "2026-05-31"))).to eq(error: "End date must be on or after start date.")
    expect(tool.execute(mode: "daily_summary", **period.merge(end_date: "2027-05-03"))).to eq(error: "Choose a daily summary range of up to 365 days.")
    expect(tool.execute(mode: "daily_summary", **period, status: "no_show")).to eq(error: "Daily summaries include completed, scheduled, and in-progress services only.")
  end
end

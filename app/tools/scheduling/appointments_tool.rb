class Scheduling::AppointmentsTool < ApplicationTool
  BOOKED_STATUSES = %w[scheduled in_progress].freeze
  SUMMARY_STATUSES = (BOOKED_STATUSES + %w[completed]).freeze

  description "Queries appointments, not available time slots. List mode returns appointment details in pages, by scheduled time. Daily summary mode returns complete counts and recorded BRL amounts per scheduled date for completed and booked (scheduled or in progress) services. Amounts are appointment values, not receipts."

  parameters do
    string :mode, enum: %w[list daily_summary], required: false, description: "Default: list. Use daily_summary for complete totals or trends over a period."
    string :start_date, required: false, description: "Inclusive first date (YYYY-MM-DD). Set both dates for a period, or set them to the same date for one day. Without dates, list defaults to upcoming booked appointments."
    string :end_date, required: false, description: "Inclusive last date (YYYY-MM-DD). Both dates are required in daily_summary, for up to 365 days."
    string :status, enum: Appointment::STATUSES, required: false, description: "Optional status filter. In daily_summary, only completed, scheduled, and in_progress are supported."
    integer :page, required: false, description: "List only: 1-based page. Default: 1. Use next_page from the previous result to continue."
    integer :limit, required: false, description: "List only: records per page. Default: 10. Max: 50."
  end

  def execute(mode: "list", start_date: nil, end_date: nil, status: nil, page: 1, limit: 10)
    return { error: "Choose list or daily_summary." } unless %w[list daily_summary].include?(mode)

    if start_date || end_date || mode == "daily_summary"
      return { error: "Provide both start_date and end_date." } unless start_date && end_date

      first = Date.iso8601(start_date)
      last = Date.iso8601(end_date)
      return { error: "End date must be on or after start date." } if last < first

      scope = Appointment.where(scheduled_at: first.beginning_of_day...(last + 1).beginning_of_day)
    else
      scope = Appointment.where(scheduled_at: Time.current..)
      scope = scope.where(status: BOOKED_STATUSES) unless status
    end
    scope = scope.where(status: status) if status

    return list(scope, page, limit) if mode == "list"
    return { error: "Choose a daily summary range of up to 365 days." } if (last - first + 1) > 365
    if status && !SUMMARY_STATUSES.include?(status)
      return { error: "Daily summaries include completed, scheduled, and in-progress services only." }
    end

    daily_summary(scope.where(status: SUMMARY_STATUSES), first, last)
  rescue Date::Error
    { error: "Invalid date. Use YYYY-MM-DD." }
  end

  private

  def list(scope, page, limit)
    return { error: "Choose a positive page number." } unless page.positive?

    size = limit.clamp(1, 50)
    appointments = scope.order(:scheduled_at, :id).offset((page - 1) * size).limit(size + 1)
      .includes(:customer, :vehicle, :service_type).to_a
    if appointments.size > size
      appointments.pop
      next_page = page + 1
    end
    { rows: appointments.map { |appointment| serialize(appointment) }, next_page: next_page }
  end

  def serialize(appointment)
    vehicle = appointment.vehicle
    {
      id: appointment.id, scheduled_at: appointment.scheduled_at.iso8601, status: appointment.status,
      customer: appointment.customer.name, service: appointment.service_type.name,
      vehicle: "#{vehicle.brand} #{vehicle.model} (#{vehicle.plate})", total_brl: appointment.total_cents / 100.0
    }
  end

  def daily_summary(scope, first, last)
    day = Arel.sql("DATE(scheduled_at)")
    grouped = scope.group(day, :status).pluck(day, :status, Arel.sql("COUNT(*)"), Arel.sql("SUM(total_cents)"))
    days = Hash.new { |index, date| index[date] = [ 0, 0, 0, 0 ] }
    grouped.each do |date, status, count, cents|
      offset = status == "completed" ? 0 : 2
      totals = days[date]
      totals[offset] += count
      totals[offset + 1] += cents
    end

    { start_date: first.iso8601, end_date: last.iso8601, days: days.sort.map { |date, (completed, completed_cents, booked, booked_cents)|
      { date: date.iso8601, completed_count: completed, completed_brl: completed_cents / 100.0,
        booked_count: booked, booked_brl: booked_cents / 100.0 }
    } }
  end
end

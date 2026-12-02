import '../parser/base_roster_parser.dart';
import 'printed_roster_identity.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/annual_leave_block_override.dart';
import '../models/duty.dart';
import '../models/duty_type.dart';
import '../models/roster_source.dart';
import 'sunday_availability_service.dart';

class DutyResolver {
  DutyResolver({SupabaseClient? supabase}) : _supabaseOverride = supabase;

  final SupabaseClient? _supabaseOverride;

  SupabaseClient get _supabase => _supabaseOverride ?? Supabase.instance.client;

  static const String _profileTableName = 'driver_profiles';
  static const String _dutyTableName = 'document_duties';
  static const String _dutyColumns =
      'duty_date, source, duty_type, turn_number, book_on, book_off, '
      'rostered_minutes, remarks, driver_number, payroll_number, '
      'driver_name, depot, amendment_code, mileage, page_number, raw_text';
  static const String _annualLeavePeriodTableName = 'annual_leave_periods';
  static const String _annualLeaveRequestTableName = 'annual_leave_requests';
  static const String _annualLeaveBlockOverrideTableName =
      'annual_leave_block_overrides';
  static const String _manualDutyTableName = 'manual_duties';

  /// Returns the highest-priority duty applicable to the signed-in user
  /// on [date].
  ///
  /// Priority:
  /// Base Roster → 10-Day → 7-Day → 48-Hour.
  Future<Duty?> getDutyForDate(DateTime date) async {
    final List<Duty> duties = await getDutiesForDate(date);

    if (duties.isEmpty) {
      return null;
    }

    return duties.first;
  }

  /// Returns every applicable duty for [date], ordered from the highest
  /// priority source to the lowest.
  ///
  /// Keeping all versions available allows a future date-details screen to
  /// show the Base, 10-Day, 7-Day and 48-Hour history.
  Future<List<Duty>> getDutiesForDate(DateTime date) async {
    final User? user = _supabase.auth.currentUser;

    if (user == null) {
      throw const DutyResolverException(
        'You must be signed in before loading roster duties.',
      );
    }

    final Map<String, dynamic>? profile = await _supabase
        .from(_profileTableName)
        .select(
          'payroll_number, roster_number, driver_number, '
          'permanently_unavailable_sundays, roster_history_start_date',
        )
        .eq('user_id', user.id)
        .maybeSingle();

    if (profile == null) {
      return const [];
    }

    final String? payrollNumber = _normaliseIdentifier(
      profile['payroll_number'],
    );

    final String? rosterNumber = _normaliseIdentifier(
      profile['roster_number'] ?? profile['driver_number'],
    );

    final String? driverNumber = _normaliseIdentifier(profile['driver_number']);
    final bool permanentlyUnavailableSundays =
        profile['permanently_unavailable_sundays'] == true;

    if (payrollNumber == null && rosterNumber == null && driverNumber == null) {
      return const [];
    }

    final duties = <Duty>[];
    final historyStart = _rosterHistoryStart(profile);
    if (historyStart == null || !_dateOnly(date).isBefore(historyStart)) {
      final dutyFilter = applicableDutyFilter(
        payrollNumber: payrollNumber,
        rosterNumber: rosterNumber,
      );
      final dutyQuery = _supabase
          .from(_dutyTableName)
          .select(_dutyColumns)
          .eq('duty_date', _databaseDate(date));
      final List<dynamic> response = await (dutyFilter == null
          ? dutyQuery
          : dutyQuery.or(dutyFilter));
      duties.addAll(
        response.whereType<Map<String, dynamic>>().where(
          (row) => matchesProfile(
            row: row,
            payrollNumber: payrollNumber,
            rosterNumber: rosterNumber,
          ),
        ).map(_dutyFromRow),
      );
      await _applyBaseRoster(duties, user.id, rosterNumber, date, date);
    }

    if (driverNumber != null) {
      final String databaseDate = _databaseDate(date);

      final List<dynamic> annualLeaveResponse = await _supabase
          .from(_annualLeavePeriodTableName)
          .select(
            'period_type, start_date, end_date, '
            'annual_leave_allocations!inner('
            'driver_number, surname, depot, source, is_confirmed, page_number'
            ')',
          )
          .lte('start_date', databaseDate)
          .gte('end_date', databaseDate)
          .eq('annual_leave_allocations.driver_number', driverNumber)
          .eq('annual_leave_allocations.is_confirmed', true);

      duties.addAll(
        annualLeaveResponse
            .whereType<Map<String, dynamic>>()
            .map((row) => _annualLeaveDutyFromRow(row: row, date: date))
            .whereType<Duty>(),
      );
    }

    final Map<String, dynamic>? grantedFloatingLeave = await _supabase
        .from(_annualLeaveRequestTableName)
        .select(
          'id, leave_date, status, request_type, notes, requested_at, '
          'decision_at',
        )
        .eq('user_id', user.id)
        .eq('leave_date', _databaseDate(date))
        .eq('request_type', 'floating')
        .eq('status', 'granted')
        .maybeSingle();

    if (grantedFloatingLeave != null) {
      duties.add(_floatingAnnualLeaveDutyFromRow(grantedFloatingLeave));
    }

    final List<dynamic> blockOverrideResponse = await _supabase
        .from(_annualLeaveBlockOverrideTableName)
        .select(
          'id, leave_year, period_type, '
          'original_start_date, original_end_date, '
          'override_start_date, override_end_date, '
          'change_type, swap_driver_number, swap_reference, notes',
        )
        .eq('user_id', user.id)
        .eq('leave_year', date.year);

    final List<AnnualLeaveBlockOverride> blockOverrides = blockOverrideResponse
        .whereType<Map<String, dynamic>>()
        .map(AnnualLeaveBlockOverride.fromMap)
        .toList(growable: false);

    final Set<String> officialBlockPeriodKeys =
        await _getOfficialBlockPeriodKeys(
          driverNumber: driverNumber,
          startYear: date.year,
          endYear: date.year,
        );

    final List<AnnualLeaveBlockOverride> effectiveBlockOverrides =
        _effectiveBlockOverrides(
          overrides: blockOverrides,
          officialPeriodKeys: officialBlockPeriodKeys,
        );

    _applyBlockOverridesForDate(
      duties: duties,
      date: date,
      overrides: effectiveBlockOverrides,
    );

    if (date.weekday == DateTime.sunday) {
      final SundayAvailabilityService sundayAvailabilityService =
          SundayAvailabilityService(supabase: _supabase);

      final bool explicitlyAvailable = await sundayAvailabilityService
          .isSundayExplicitlyAvailable(date);

      if (permanentlyUnavailableSundays) {
        _applyPermanentSundayUnavailability(
          duties: duties,
          sundayDates: <String>{_databaseDate(date)},
          explicitlyAvailableSundayDates: explicitlyAvailable
              ? <String>{_databaseDate(date)}
              : const <String>{},
        );
      } else {
        final Set<String> postBlockSundayDates = await _getPostBlockSundayDates(
          startDate: date,
          endDate: date,
          driverNumber: driverNumber,
          overrides: effectiveBlockOverrides,
        );

        if (postBlockSundayDates.contains(_databaseDate(date))) {
          _applyPostBlockSundayUnavailability(
            duties: duties,
            postBlockSundayDates: postBlockSundayDates,
            explicitlyAvailableSundayDates: explicitlyAvailable
                ? <String>{_databaseDate(date)}
                : const <String>{},
          );
        }
      }
    }

    final List<dynamic> manualDutyResponse = await _supabase
        .from(_manualDutyTableName)
        .select(
          'duty_date, duty_type, turn_number, book_on, book_off, '
          'rostered_minutes, remarks, manual_change_type, display_source, updated_at',
        )
        .eq('user_id', user.id)
        .eq('duty_date', _databaseDate(date));

    final Map<String, dynamic>? latestManualDuty = _latestManualDutyForDate(
      manualDutyResponse,
    );

    if (latestManualDuty != null) {
      duties.add(_manualDutyFromRow(latestManualDuty));
    }

    duties.sort(_compareDuties);

    return List<Duty>.unmodifiable(duties);
  }

  /// Loads and resolves every duty between [startDate] and [endDate],
  /// inclusive.
  ///
  /// The signed-in driver's profile is loaded once, followed by one query
  /// each for parsed roster duties, Annual Leave and manual duties.
  Future<Map<String, Duty>> getResolvedDutiesForRange(
    DateTime startDate,
    DateTime endDate, {
    void Function(Map<String, Duty> base, Map<String, Duty> allocated)?
        onRosterVersions,
  }) async {
    final DateTime start = DateTime(
      startDate.year,
      startDate.month,
      startDate.day,
    );
    final DateTime end = DateTime(endDate.year, endDate.month, endDate.day);

    if (end.isBefore(start)) {
      throw const DutyResolverException(
        'The roster range end date cannot be before the start date.',
      );
    }

    final User? user = _supabase.auth.currentUser;

    if (user == null) {
      throw const DutyResolverException(
        'You must be signed in before loading roster duties.',
      );
    }

    final Map<String, dynamic>? profile = await _supabase
        .from(_profileTableName)
        .select(
          'payroll_number, roster_number, driver_number, '
          'permanently_unavailable_sundays, roster_history_start_date',
        )
        .eq('user_id', user.id)
        .maybeSingle();

    if (profile == null) {
      return const <String, Duty>{};
    }

    final String? payrollNumber = _normaliseIdentifier(
      profile['payroll_number'],
    );

    final String? rosterNumber = _normaliseIdentifier(
      profile['roster_number'] ?? profile['driver_number'],
    );

    final String? driverNumber = _normaliseIdentifier(profile['driver_number']);
    final bool permanentlyUnavailableSundays =
        profile['permanently_unavailable_sundays'] == true;

    if (payrollNumber == null && rosterNumber == null && driverNumber == null) {
      return const <String, Duty>{};
    }

    final historyStart = _rosterHistoryStart(profile);
    final rosterStart =
        historyStart != null && historyStart.isAfter(start) ? historyStart : start;
    final String databaseStart = _databaseDate(start);
    final String databaseEnd = _databaseDate(end);

    // Filtering before PostgREST's default row limit prevents shared
    // roster sheets for other drivers pushing this user's shifts out.
    final dutyFilter = applicableDutyFilter(
      payrollNumber: payrollNumber,
      rosterNumber: rosterNumber,
    );
    final dutyQuery = _supabase
        .from(_dutyTableName)
        .select(_dutyColumns)
        .gte('duty_date', _databaseDate(rosterStart))
        .lte('duty_date', databaseEnd);

    // These reads share only the profile/range and can run together.
    final responses = await Future.wait<Object?>([
      dutyFilter == null ? dutyQuery : dutyQuery.or(dutyFilter),
      driverNumber == null ? Future.value(<dynamic>[]) : _supabase
          .from(_annualLeavePeriodTableName)
          .select(
            'period_type, start_date, end_date, '
            'annual_leave_allocations!inner('
            'driver_number, surname, depot, source, is_confirmed, page_number'
            ')',
          )
          .lte('start_date', databaseEnd)
          .gte('end_date', databaseStart)
          .eq('annual_leave_allocations.driver_number', driverNumber)
          .eq('annual_leave_allocations.is_confirmed', true),
      _supabase
        .from(_annualLeaveRequestTableName)
        .select(
          'id, leave_date, status, request_type, notes, requested_at, '
          'decision_at',
        )
        .eq('user_id', user.id)
        .eq('request_type', 'floating')
        .eq('status', 'granted')
        .gte('leave_date', databaseStart)
        .lte('leave_date', databaseEnd),
      _supabase
        .from(_annualLeaveBlockOverrideTableName)
        .select(
          'id, leave_year, period_type, '
          'original_start_date, original_end_date, '
          'override_start_date, override_end_date, '
          'change_type, swap_driver_number, swap_reference, notes',
        )
        .eq('user_id', user.id)
        .gte('leave_year', start.year)
        .lte('leave_year', end.year),
      _supabase
        .from(_manualDutyTableName)
        .select(
          'duty_date, duty_type, turn_number, book_on, book_off, '
          'rostered_minutes, remarks, manual_change_type, display_source, updated_at',
        )
        .eq('user_id', user.id)
        .gte('duty_date', databaseStart)
        .lte('duty_date', databaseEnd),
      _getOfficialBlockPeriodKeys(
          driverNumber: driverNumber,
          startYear: start.year,
          endYear: end.year,
        ),
      SundayAvailabilityService(supabase: _supabase)
          .getAvailableSundayDatesForRange(start, end),
      rosterStart.isAfter(end)
          ? Future.value(<_BaseRosterCycle>[])
          : _loadBaseRosters(user.id, rosterNumber, end),
    ]);

    final List<Duty> duties = <Duty>[];

    final List<dynamic> parsedDutyResponse = responses[0] as List<dynamic>;

    duties.addAll(
      parsedDutyResponse
          .whereType<Map<String, dynamic>>()
          .where(
            (row) => matchesProfile(
              row: row,
              payrollNumber: payrollNumber,
              rosterNumber: rosterNumber,
            ),
          )
          .map(_dutyFromRow),
    );

    _projectBaseRosters(
      duties, responses[7] as List<_BaseRosterCycle>, rosterStart, end,
    );

    if (onRosterVersions != null) {
      onRosterVersions(
        resolveByDate(duties.where((duty) => duty.source == RosterSource.baseRoster).toList()),
        resolveByDate(duties.where((duty) => duty.source == RosterSource.tenDay ||
          duty.source == RosterSource.sevenDay || duty.source == RosterSource.fortyEightHour).toList()),
      );
    }

    if (driverNumber != null) {
      final List<dynamic> annualLeaveResponse = responses[1] as List<dynamic>;

      for (final Map<String, dynamic> row
          in annualLeaveResponse.whereType<Map<String, dynamic>>()) {
        final String? periodStartValue = _nullableString(row['start_date']);
        final String? periodEndValue = _nullableString(row['end_date']);

        if (periodStartValue == null || periodEndValue == null) {
          continue;
        }

        final DateTime periodStart = DateTime.parse(periodStartValue);
        final DateTime periodEnd = DateTime.parse(periodEndValue);

        DateTime current = periodStart.isAfter(start) ? periodStart : start;
        final DateTime finalDate = periodEnd.isBefore(end) ? periodEnd : end;

        while (!current.isAfter(finalDate)) {
          final Duty? duty = _annualLeaveDutyFromRow(row: row, date: current);

          if (duty != null) {
            duties.add(duty);
          }

          current = current.add(const Duration(days: 1));
        }
      }
    }

    final List<dynamic> grantedFloatingLeaveResponse = responses[2] as List<dynamic>;

    duties.addAll(
      grantedFloatingLeaveResponse.whereType<Map<String, dynamic>>().map(
        _floatingAnnualLeaveDutyFromRow,
      ),
    );

    final List<dynamic> blockOverrideResponse = responses[3] as List<dynamic>;

    final List<AnnualLeaveBlockOverride> blockOverrides = blockOverrideResponse
        .whereType<Map<String, dynamic>>()
        .map(AnnualLeaveBlockOverride.fromMap)
        .toList(growable: false);

    final Set<String> officialBlockPeriodKeys = responses[5] as Set<String>;

    final List<AnnualLeaveBlockOverride> effectiveBlockOverrides =
        _effectiveBlockOverrides(
          overrides: blockOverrides,
          officialPeriodKeys: officialBlockPeriodKeys,
        );

    if (effectiveBlockOverrides.isNotEmpty) {
      _applyBlockOverridesForRange(
        duties: duties,
        start: start,
        end: end,
        overrides: effectiveBlockOverrides,
      );
    }

    final Set<String> explicitlyAvailableSundayDates = responses[6] as Set<String>;

    if (permanentlyUnavailableSundays) {
      final Set<String> sundayDates = _sundayDatesF
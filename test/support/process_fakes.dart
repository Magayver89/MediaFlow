import 'package:mediaflow/services/process/process_runner.dart';

final class FakeProcessRunner implements ProcessRunner {
  FakeProcessRunner(this.response);
  final ProcessReport Function(ProcessRequest) response;
  final requests = <ProcessRequest>[];

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    requests.add(request);
    final report = cancellation?.isCancelled == true
        ? const ProcessReport(ProcessOutcome.cancelled)
        : response(request);
    if (report.stdout.isNotEmpty) {
      onOutput?.call((channel: OutputChannel.stdout, text: report.stdout));
    }
    if (report.stderr.isNotEmpty) {
      onOutput?.call((channel: OutputChannel.stderr, text: report.stderr));
    }
    return report;
  }
}

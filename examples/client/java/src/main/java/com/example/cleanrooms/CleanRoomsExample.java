package com.example.cleanrooms;

import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

import software.amazon.awssdk.services.cleanrooms.CleanRoomsClient;
import software.amazon.awssdk.services.cleanrooms.model.AccessDeniedException;
import software.amazon.awssdk.services.cleanrooms.model.CollaborationAnalysisTemplateSummary;
import software.amazon.awssdk.services.cleanrooms.model.MembershipSummary;
import software.amazon.awssdk.services.cleanrooms.model.ProtectedQuery;
import software.amazon.awssdk.services.cleanrooms.model.ProtectedQuerySQLParameters;
import software.amazon.awssdk.services.cleanrooms.model.ProtectedQueryStatus;
import software.amazon.awssdk.services.cleanrooms.model.ProtectedQuerySummary;
import software.amazon.awssdk.services.cleanrooms.model.ProtectedQueryType;
import software.amazon.awssdk.services.cleanrooms.model.SchemaSummary;
import software.amazon.awssdk.services.cleanrooms.model.SchemaType;
import software.amazon.awssdk.services.cleanrooms.model.TargetProtectedQueryStatus;
import software.amazon.awssdk.services.cleanrooms.model.ValidationException;
import software.amazon.awssdk.services.s3.S3Client;
import software.amazon.awssdk.services.s3.model.S3Object;

/**
 * Minimal AWS Clean Rooms client — running an analysis, without the console.
 *
 * <p>Terraform builds the collaboration; it cannot run a query. StartProtectedQuery,
 * GetProtectedQuery and the rest have no CloudFormation or Terraform representation,
 * by design — a query is an operation, not a resource. This class is the smallest
 * thing that covers the whole loop, and is meant to be COPIED AND EDITED rather than
 * used as a library.
 *
 * <pre>
 *   export AWS_PROFILE=... AWS_REGION=...
 *
 *   mvn -q exec:java -Dexec.args="discover"
 *   mvn -q exec:java -Dexec.args='sql SELECT c.segment AS segment, COUNT(*) AS n FROM ...'
 *   mvn -q exec:java -Dexec.args="template &lt;templateArn&gt; key=value"
 *   mvn -q exec:java -Dexec.args="history"
 *   mvn -q exec:java -Dexec.args="results &lt;queryId&gt;"
 *   mvn -q exec:java -Dexec.args="cancel &lt;queryId&gt;"
 * </pre>
 *
 * <p>Credentials and region come from the normal SDK chain, so the creator and the
 * member run this identical class against their own accounts.
 */
public final class CleanRoomsExample {

    /** Optional. With exactly one ACTIVE membership this class finds it itself. */
    private static final String MEMBERSHIP_ID_ENV = System.getenv("CR_MEMBERSHIP_ID");

    private final CleanRoomsClient cleanRooms = CleanRoomsClient.create();
    private final S3Client s3 = S3Client.create();
    private String membershipId;

    // ---------------------------------------------------------------------------
    // Finding the handle
    // ---------------------------------------------------------------------------

    /**
     * Every query-time API is scoped to a MEMBERSHIP, never a collaboration.
     *
     * <p>A collaboration you have been invited to but not joined has no membership and
     * nothing to query against. There is no accept-invitation API: creating the
     * membership (Terraform) <em>is</em> accepting.
     */
    private String membershipId() {
        if (membershipId != null) {
            return membershipId;
        }
        if (MEMBERSHIP_ID_ENV != null && !MEMBERSHIP_ID_ENV.isBlank()) {
            return membershipId = MEMBERSHIP_ID_ENV;
        }
        List<MembershipSummary> active = cleanRooms.listMemberships(r -> {}).membershipSummaries()
                .stream()
                .filter(m -> m.statusAsString().equals("ACTIVE"))
                .collect(Collectors.toList());
        if (active.isEmpty()) {
            throw die("no ACTIVE membership. Has the membership been created?");
        }
        if (active.size() > 1) {
            String names = active.stream()
                    .map(m -> m.id() + " (" + m.collaborationName() + ")")
                    .collect(Collectors.joining(", "));
            throw die("several memberships; set CR_MEMBERSHIP_ID to one of: " + names);
        }
        return membershipId = active.get(0).id();
    }

    /** Everything you need before writing a query. */
    private void discover() {
        String mid = membershipId();
        var m = cleanRooms.getMembership(r -> r.membershipIdentifier(mid)).membership();

        System.out.printf("membership    %s  (%s)%n", mid, m.statusAsString());
        System.out.printf("collaboration %s  %s%n", m.collaborationId(), m.collaborationName());

        // Abilities are granted by the creator at invitation time and are
        // replacement-only. Without CAN_QUERY, submitting anything is refused.
        var abilities = m.memberAbilitiesAsStrings();
        System.out.printf("abilities     %s%n",
                abilities.isEmpty() ? "[] (data contributor only)" : abilities);

        var defaults = m.defaultResultConfiguration();
        if (defaults != null && defaults.outputConfiguration() != null
                && defaults.outputConfiguration().s3() != null) {
            var out = defaults.outputConfiguration().s3();
            System.out.printf("results       s3://%s/%s as %s%n",
                    out.bucket(),
                    out.keyPrefix() == null ? "" : out.keyPrefix(),
                    out.resultFormatAsString());
        }

        // THE NAME IN YOUR SQL IS THIS ONE. It is the configured table ASSOCIATION
        // name chosen when the table was brought into the collaboration — usually
        // neither the Glue table name nor the configured table name.
        System.out.println("\ntables you may reference in SQL:");
        List<SchemaSummary> schemas = cleanRooms.listSchemas(r -> r
                .collaborationIdentifier(m.collaborationId())
                .schemaType(SchemaType.TABLE)).schemaSummaries();
        for (SchemaSummary s : schemas) {
            String rules = s.analysisRuleTypesAsStrings().isEmpty()
                    ? "none" : String.join(",", s.analysisRuleTypesAsStrings());
            System.out.printf("  %-24s %-12s from %s%n", s.name(), rules, s.creatorAccountId());
        }

        // An approved analysis. Being listed does NOT make it runnable: templates may
        // only reference tables whose analysis rule is CUSTOM. Point one at an
        // AGGREGATION or LIST table and StartProtectedQuery rejects it outright with
        // "have an analysis rule type other than Custom".
        System.out.println("\nanalysis templates (CUSTOM-rule tables only):");
        List<CollaborationAnalysisTemplateSummary> tpls =
                cleanRooms.listCollaborationAnalysisTemplates(r -> r
                        .collaborationIdentifier(m.collaborationId()))
                        .collaborationAnalysisTemplateSummaries();
        if (tpls.isEmpty()) {
            System.out.println("  (none — use ad hoc SQL)");
        }
        for (CollaborationAnalysisTemplateSummary t : tpls) {
            System.out.printf("  %-24s %s%n", t.name(), t.arn());
        }
    }

    // ---------------------------------------------------------------------------
    // Submitting
    // ---------------------------------------------------------------------------

    /**
     * Submit and return the query id. {@code type} only ever takes SQL.
     *
     * <p>Note the two distinct ways an analysis can be refused, which are easy to
     * conflate:
     *
     * <ul>
     *   <li>REJECTED HERE, synchronously, as a ValidationException — the request
     *       itself is invalid. Nothing runs and nothing is billed.
     *   <li>ACCEPTED here and later FAILED — the analysis rule or the SQL engine
     *       refused it. Compute has been billed by then. See {@link #await}.
     * </ul>
     */
    private String start(ProtectedQuerySQLParameters params) {
        ProtectedQuery q;
        try {
            q = cleanRooms.startProtectedQuery(r -> r
                    .type(ProtectedQueryType.SQL)
                    .membershipIdentifier(membershipId())
                    .sqlParameters(params)
                    // Omit resultConfiguration to use the membership default, which is
                    // what Terraform set. Overriding it changes the bucket but NOT the
                    // role Clean Rooms writes with — there is no roleArn here — so
                    // naming a bucket that role cannot write to runs the query, bills
                    // the compute, and fails at the very end.
            ).protectedQuery();
        } catch (ValidationException e) {
            throw die("rejected before running (nothing billed):\n  " + e.awsErrorDetails().errorMessage());
        } catch (AccessDeniedException e) {
            throw die("access denied:\n  " + e.awsErrorDetails().errorMessage()
                    + "\n  Check you hold CAN_QUERY — see `discover` — and that IAM grants"
                    + " cleanrooms:StartProtectedQuery.");
        }
        System.out.println("submitted " + q.id());
        return q.id();
    }

    /** Ad hoc SQL. This is how you query AGGREGATION and LIST tables. */
    private String runSql(String queryString) {
        return start(ProtectedQuerySQLParameters.builder().queryString(queryString).build());
    }

    /** An approved analysis. {@code parameters} are the template's own, all strings. */
    private String runTemplate(String templateArn, Map<String, String> parameters) {
        var b = ProtectedQuerySQLParameters.builder().analysisTemplateArn(templateArn);
        if (parameters != null && !parameters.isEmpty()) {
            b.parameters(parameters);
        }
        return start(b.build());
    }

    /**
     * There are no waiters for this service, so poll.
     *
     * <p>SUBMITTED means queued; STARTED means compute is running. TIMED_OUT is the
     * service giving up, which is not the same as this loop giving up while the query
     * is still running server-side.
     */
    private ProtectedQuery await(String queryId) {
        Instant deadline = Instant.now().plus(Duration.ofMinutes(30));
        while (true) {
            ProtectedQuery q = get(queryId);
            ProtectedQueryStatus status = q.status();
            if (status == ProtectedQueryStatus.SUCCESS
                    || status == ProtectedQueryStatus.FAILED
                    || status == ProtectedQueryStatus.CANCELLED
                    || status == ProtectedQueryStatus.TIMED_OUT) {
                Long ms = q.statistics() == null ? null : q.statistics().totalDurationInMillis();
                System.out.println(q.statusAsString() + (ms == null ? "" : " in " + (ms / 1000.0) + "s"));
                if (status != ProtectedQueryStatus.SUCCESS) {
                    // A FAILED query is a NORMAL outcome, and compute has already been
                    // billed. The message is the analysis rule or the SQL engine
                    // explaining a refusal — e.g. "Aggregate on star is not supported
                    // when querying tables with differential privacy turned on".
                    String msg = q.error() == null ? "(no message)" : q.error().message();
                    System.err.println("  " + msg);
                }
                return q;
            }
            System.out.println("  " + q.statusAsString() + "...");
            if (Instant.now().isAfter(deadline)) {
                throw die("gave up waiting; query " + queryId + " is still running server-side");
            }
            sleep(Duration.ofSeconds(10));
        }
    }

    private ProtectedQuery get(String queryId) {
        return cleanRooms.getProtectedQuery(r -> r
                .membershipIdentifier(membershipId())
                .protectedQueryIdentifier(queryId)).protectedQuery();
    }

    // ---------------------------------------------------------------------------
    // Reading results
    // ---------------------------------------------------------------------------

    /**
     * Results come back through S3, not the API response.
     *
     * <p>{@code result.output.s3.location} is a PREFIX, not a file — even with
     * singleFileOutput. It also holds a zero-byte {@code _SUCCESS} marker, so filter.
     */
    private void fetch(String queryId, int limit) {
        ProtectedQuery q = get(queryId);
        if (q.status() != ProtectedQueryStatus.SUCCESS) {
            throw die("query is " + q.statusAsString() + ", no results");
        }
        var output = q.result() == null ? null : q.result().output();
        if (output == null) {
            throw die("no output on a SUCCESS query — unexpected");
        }
        if (output.memberList() != null && !output.memberList().isEmpty()) {
            // Results were delivered to another member. The querying account genuinely
            // cannot read them; there is no location to fetch.
            String accounts = output.memberList().stream()
                    .map(x -> x.accountId()).collect(Collectors.joining(", "));
            throw die("results went to other members (" + accounts + "), not to you");
        }

        String location = output.s3().location();          // s3://bucket/prefix/<queryId>/
        String withoutScheme = location.substring("s3://".length());
        int slash = withoutScheme.indexOf('/');
        String bucket = withoutScheme.substring(0, slash);
        String prefix = withoutScheme.substring(slash + 1);

        List<S3Object> objects = s3.listObjectsV2(r -> r.bucket(bucket).prefix(prefix))
                .contents().stream()
                .filter(o -> o.size() > 0 && !o.key().endsWith("_SUCCESS"))
                .collect(Collectors.toList());
        if (objects.isEmpty()) {
            throw die("no result objects under " + location);
        }

        String format = q.resultConfiguration().outputConfiguration().s3().resultFormatAsString();
        System.out.printf("%d object(s), %s, under %s%n", objects.size(), format, location);

        if (!"CSV".equals(format)) {
            // PARQUET is the other option. Parsing it needs a further dependency, left
            // out deliberately so this sample has only two.
            objects.forEach(o -> System.out.println("  s3://" + bucket + "/" + o.key()));
            return;
        }

        for (S3Object o : objects) {
            byte[] body = s3.getObjectAsBytes(r -> r.bucket(bucket).key(o.key())).asByteArray();
            String[] lines = new String(body, StandardCharsets.UTF_8).split("\n");
            for (int i = 0; i < Math.min(lines.length, limit + 1); i++) {
                // Naive split: fine for these fixtures, but a value containing a comma
                // needs a real CSV parser. Columns you did not alias come back as
                // column__0, column__1... so always write `SELECT c.segment AS segment`.
                System.out.println("  " + lines[i].replace(",", " | "));
            }
            if (lines.length > limit + 1) {
                System.out.printf("  ... %d more rows%n", lines.length - limit - 1);
            }
        }
    }

    private void history(int limit) {
        List<ProtectedQuerySummary> qs = cleanRooms.listProtectedQueries(r -> r
                .membershipIdentifier(membershipId())
                .maxResults(limit)).protectedQueries();
        for (ProtectedQuerySummary q : qs) {
            System.out.printf("  %s  %-10s %s%n", q.createTime(), q.statusAsString(), q.id());
        }
    }

    private void cancel(String queryId) {
        cleanRooms.updateProtectedQuery(r -> r
                .membershipIdentifier(membershipId())
                .protectedQueryIdentifier(queryId)
                .targetStatus(TargetProtectedQueryStatus.CANCELLED));
        System.out.println("cancelled " + queryId);
    }

    // ---------------------------------------------------------------------------

    public static void main(String[] args) {
        if (args.length == 0 || args[0].equals("-h") || args[0].equals("--help")) {
            System.out.println("commands: discover | sql <query> | template <arn> [k=v ...]"
                    + " | results <queryId> | history | cancel <queryId>");
            return;
        }
        CleanRoomsExample app = new CleanRoomsExample();
        String cmd = args[0];
        List<String> rest = new ArrayList<>(List.of(args).subList(1, args.length));
        switch (cmd) {
            case "discover" -> app.discover();
            case "sql" -> {
                if (rest.isEmpty()) {
                    throw die("usage: sql <query>");
                }
                // exec:java splits on spaces, so rejoin the SQL.
                String qid = app.runSql(String.join(" ", rest));
                if (app.await(qid).status() == ProtectedQueryStatus.SUCCESS) {
                    app.fetch(qid, 20);
                }
            }
            case "template" -> {
                if (rest.isEmpty()) {
                    throw die("usage: template <analysisTemplateArn> [k=v ...]");
                }
                Map<String, String> params = new HashMap<>();
                for (String kv : rest.subList(1, rest.size())) {
                    int eq = kv.indexOf('=');
                    if (eq > 0) {
                        params.put(kv.substring(0, eq), kv.substring(eq + 1));
                    }
                }
                String qid = app.runTemplate(rest.get(0), params);
                if (app.await(qid).status() == ProtectedQueryStatus.SUCCESS) {
                    app.fetch(qid, 20);
                }
            }
            case "results" -> app.fetch(rest.get(0), 20);
            case "history" -> app.history(10);
            case "cancel" -> app.cancel(rest.get(0));
            default -> throw die("unknown command '" + cmd + "'; see --help");
        }
    }

    private static RuntimeException die(String message) {
        System.err.println(message);
        System.exit(1);
        return new IllegalStateException(message);   // unreachable; keeps the compiler happy
    }

    private static void sleep(Duration d) {
        try {
            Thread.sleep(d.toMillis());
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw die("interrupted");
        }
    }
}

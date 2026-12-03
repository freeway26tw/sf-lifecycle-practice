/**
 * Returns Lead pipeline metrics and the most recent Leads for the leadDashboard widget.
 * Callable from Agentforce Actions, Flows, and the SFLeadInquiry MCP server.
 * Metrics: total Leads, Leads created this week, conversion rate (converted Lead status
 * or IsConverted), and qualified Leads (Status = Working - Contacted).
 */
global with sharing class GetLeadDashboardAction {

    private static final Integer DEFAULT_RECENT_LIMIT = 10;
    private static final Integer MAX_RECENT_LIMIT = 50;
    private static final String QUALIFIED_STATUS = 'Working - Contacted';

    // ─── Invocable Method ────────────────────────────────────────────────────

    /**
     * Builds one dashboard per request. All requests share the same metric queries.
     * @param requests List of Request inputs; each may set how many recent Leads to list
     * @return List of Response outputs; one per request, in the same order
     */
    @InvocableMethod(
        label='Get Lead Dashboard'
        description='Shows a dashboard of all Leads: total Leads, new this week, conversion rate, qualified Leads, and a table of the most recent Leads.'
        category='Lead'
    )
    global static List<Response> execute(List<Request> requests) {
        List<Response> responses = new List<Response>();
        if (requests == null || requests.isEmpty()) {
            return responses;
        }

        Integer largestLimit = 0;
        for (Request req : requests) {
            largestLimit = Math.max(largestLimit, resolveLimit(req));
        }

        Metrics metrics;
        List<Lead> recentLeads;
        try {
            metrics = queryMetrics();
            recentLeads = queryRecentLeads(largestLimit);
        } catch (QueryException e) {
            for (Request req : requests) {
                responses.add(failure(e.getMessage()));
            }
            return responses;
        }

        for (Request req : requests) {
            Response res = new Response();
            res.isSuccess = true;
            res.dashboard = new Dashboard(metrics, recentLeads, resolveLimit(req));
            responses.add(res);
        }
        return responses;
    }

    // ─── Queries ─────────────────────────────────────────────────────────────

    private static Metrics queryMetrics() {
        Set<String> convertedStatuses = new Set<String>();
        for (LeadStatus status : [SELECT ApiName FROM LeadStatus WHERE IsConverted = true WITH USER_MODE]) {
            convertedStatuses.add(status.ApiName);
        }

        Metrics metrics = new Metrics();
        metrics.totalLeads = [SELECT COUNT() FROM Lead WITH USER_MODE];
        metrics.newLeadsThisWeek = [SELECT COUNT() FROM Lead WHERE CreatedDate = THIS_WEEK WITH USER_MODE];
        metrics.qualifiedLeads = [SELECT COUNT() FROM Lead WHERE Status = :QUALIFIED_STATUS WITH USER_MODE];
        Integer convertedLeads = [
            SELECT COUNT() FROM Lead
            WHERE IsConverted = true OR Status IN :convertedStatuses
            WITH USER_MODE
        ];
        metrics.conversionRate = metrics.totalLeads == 0
            ? 0
            : (Decimal.valueOf(convertedLeads) * 100 / metrics.totalLeads).setScale(1);
        return metrics;
    }

    private static List<Lead> queryRecentLeads(Integer recentLimit) {
        return [
            SELECT Id, FirstName, LastName, Company, LeadSource, Status, CreatedDate
            FROM Lead
            WITH USER_MODE
            ORDER BY CreatedDate DESC, Id DESC
            LIMIT :recentLimit
        ];
    }

    // ─── Helpers ─────────────────────────────────────────────────────────────

    private static Integer resolveLimit(Request req) {
        Integer requested = req?.recentLimit;
        if (requested == null || requested < 1) {
            return DEFAULT_RECENT_LIMIT;
        }
        return Math.min(requested, MAX_RECENT_LIMIT);
    }

    private static Response failure(String message) {
        Response res = new Response();
        res.isSuccess = false;
        res.errorMessage = message;
        return res;
    }

    // ─── Request / Response DTOs ─────────────────────────────────────────────

    /**
     * Input parameters supplied by the calling Action, Flow, or MCP client.
     */
    global class Request {
        @InvocableVariable(label='Recent Lead Count' description='How many of the most recent Leads to list in the table (default 10, max 50)')
        global Integer recentLimit;
    }

    /**
     * Output returned to the calling Action, Flow, or MCP client.
     */
    global class Response {
        @InvocableVariable(label='Success' description='Whether the dashboard was built')
        global Boolean isSuccess;

        @InvocableVariable(label='Error Message' description='Error details if the action failed')
        global String errorMessage;

        @InvocableVariable(label='Dashboard' description='Lead metrics and the most recent Leads')
        global Dashboard dashboard;
    }

    /**
     * Dashboard payload bound to the leadDashboard widget (metrics + recentLeads).
     */
    global class Dashboard {
        @InvocableVariable(label='Metrics' description='Lead pipeline metrics')
        global Metrics metrics;

        @InvocableVariable(label='Recent Leads' description='Most recent Leads, newest first')
        global List<RecentLead> recentLeads;

        global Dashboard() {
            this.recentLeads = new List<RecentLead>();
        }

        global Dashboard(Metrics metrics, List<Lead> leads, Integer recentLimit) {
            this();
            this.metrics = metrics;
            for (Integer i = 0; i < Math.min(leads.size(), recentLimit); i++) {
                this.recentLeads.add(new RecentLead(leads[i]));
            }
        }
    }

    /**
     * Lead pipeline metrics shown in the dashboard's metric cards.
     */
    global class Metrics {
        @InvocableVariable(label='Total Leads' description='Number of Leads visible to the user')
        global Integer totalLeads;

        @InvocableVariable(label='New Leads This Week' description='Leads created this week')
        global Integer newLeadsThisWeek;

        @InvocableVariable(label='Conversion Rate' description='Percent of Leads converted or in a converted status, one decimal place')
        global Decimal conversionRate;

        @InvocableVariable(label='Qualified Leads' description='Leads with Status = Working - Contacted')
        global Integer qualifiedLeads;
    }

    /**
     * One row of the Recent Leads table. Field names match the widget table column keys.
     */
    global class RecentLead {
        @InvocableVariable(label='Lead Id' description='Id of the Lead')
        global String leadId;

        @InvocableVariable(label='Name' description='Lead full name')
        global String name;

        @InvocableVariable(label='Company' description='Lead company')
        global String company;

        @InvocableVariable(label='Source' description='Lead source')
        global String source;

        @InvocableVariable(label='Status' description='Lead status')
        global String status;

        @InvocableVariable(label='Created Date' description='Creation date as yyyy-MM-dd')
        global String createdDate;

        global RecentLead() {
            this.name = '';
        }

        global RecentLead(Lead lead) {
            this.leadId = lead.Id;
            this.name = String.isBlank(lead.FirstName) ? lead.LastName : lead.FirstName + ' ' + lead.LastName;
            this.company = lead.Company;
            this.source = lead.LeadSource;
            this.status = lead.Status;
            this.createdDate = lead.CreatedDate?.format('yyyy-MM-dd');
        }
    }
}

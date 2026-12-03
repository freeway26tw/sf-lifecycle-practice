/**
 * Unit tests for GetLeadDashboardAction.
 * Covers metric calculation, recent-Lead ordering and limits, and empty input.
 */
@IsTest
private class GetLeadDashboardActionTest {

    @TestSetup
    static void makeData() {
        String convertedStatus = [SELECT ApiName FROM LeadStatus WHERE IsConverted = true LIMIT 1].ApiName;
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 6; i++) {
            leads.add(new Lead(FirstName = 'Test', LastName = 'Lead ' + i, Company = 'Company ' + i, LeadSource = 'Web', Status = 'Open - Not Contacted'));
        }
        leads[0].Status = 'Working - Contacted';
        leads[1].Status = 'Working - Contacted';
        leads[2].Status = convertedStatus;
        leads[3].FirstName = null;
        insert leads;
    }

    private static GetLeadDashboardAction.Request requestWithLimit(Integer recentLimit) {
        GetLeadDashboardAction.Request req = new GetLeadDashboardAction.Request();
        req.recentLimit = recentLimit;
        return req;
    }

    @IsTest
    static void execute_default_returnsMetrics() {
        Test.startTest();
        List<GetLeadDashboardAction.Response> responses = GetLeadDashboardAction.execute(
            new List<GetLeadDashboardAction.Request>{ new GetLeadDashboardAction.Request() }
        );
        Test.stopTest();

        GetLeadDashboardAction.Response res = responses[0];
        Assert.isTrue(res.isSuccess, 'Dashboard should build');
        Assert.areEqual(6, res.dashboard.metrics.totalLeads);
        Assert.areEqual(6, res.dashboard.metrics.newLeadsThisWeek, 'All test Leads were created this week');
        Assert.areEqual(2, res.dashboard.metrics.qualifiedLeads);
        Assert.areEqual(16.7, res.dashboard.metrics.conversionRate, '1 of 6 Leads in a converted status');
        Assert.areEqual(6, res.dashboard.recentLeads.size(), 'Default limit of 10 lists all 6 Leads');
    }

    @IsTest
    static void execute_withLimit_capsRecentLeads() {
        Test.startTest();
        List<GetLeadDashboardAction.Response> responses = GetLeadDashboardAction.execute(
            new List<GetLeadDashboardAction.Request>{ requestWithLimit(2), requestWithLimit(0) }
        );
        Test.stopTest();

        Assert.areEqual(2, responses[0].dashboard.recentLeads.size(), 'Explicit limit respected');
        Assert.areEqual(6, responses[1].dashboard.recentLeads.size(), 'Invalid limit falls back to default');
        GetLeadDashboardAction.RecentLead row = responses[0].dashboard.recentLeads[0];
        Assert.isNotNull(row.leadId);
        Assert.areEqual('Web', row.source);
        Assert.isNotNull(row.createdDate);
    }

    @IsTest
    static void execute_leadWithoutFirstName_usesLastName() {
        Test.startTest();
        List<GetLeadDashboardAction.Response> responses = GetLeadDashboardAction.execute(
            new List<GetLeadDashboardAction.Request>{ requestWithLimit(50) }
        );
        Test.stopTest();

        Set<String> names = new Set<String>();
        for (GetLeadDashboardAction.RecentLead row : responses[0].dashboard.recentLeads) {
            names.add(row.name);
        }
        Assert.isTrue(names.contains('Lead 3'), 'Name falls back to LastName when FirstName is blank');
        Assert.isTrue(names.contains('Test Lead 0'));
    }

    @IsTest
    static void execute_noLeads_returnsZeroRate() {
        delete [SELECT Id FROM Lead];

        Test.startTest();
        GetLeadDashboardAction.Response res = GetLeadDashboardAction.execute(
            new List<GetLeadDashboardAction.Request>{ new GetLeadDashboardAction.Request() }
        )[0];
        Test.stopTest();

        Assert.areEqual(0, res.dashboard.metrics.totalLeads);
        Assert.areEqual(0, res.dashboard.metrics.conversionRate, 'No division by zero');
        Assert.areEqual(0, res.dashboard.recentLeads.size());
    }

    @IsTest
    static void execute_emptyInput_returnsEmptyList() {
        Assert.areEqual(0, GetLeadDashboardAction.execute(new List<GetLeadDashboardAction.Request>()).size());
        Assert.areEqual(0, GetLeadDashboardAction.execute(null).size());
    }

    @IsTest
    static void dashboard_defaultConstructors_initialize() {
        Assert.areEqual(0, new GetLeadDashboardAction.Dashboard().recentLeads.size());
        Assert.areEqual('', new GetLeadDashboardAction.RecentLead().name);
    }
}

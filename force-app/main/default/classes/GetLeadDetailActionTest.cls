/**
 * Unit tests for GetLeadDetailAction.
 * Covers the success mapping, missing input, record not found, and bulk ordering.
 */
@IsTest
private class GetLeadDetailActionTest {

    @TestSetup
    static void makeData() {
        insert new List<Lead>{
            new Lead(
                FirstName = 'Ada',
                LastName = 'Lovelace',
                Company = 'Analytical Engines Ltd',
                Title = 'CTO',
                Email = 'ada@example.com',
                Phone = '555-0100',
                Status = 'Open - Not Contacted',
                Rating = 'Hot',
                LeadSource = 'Web',
                Industry = 'Technology',
                AnnualRevenue = 1500000
            ),
            new Lead(LastName = 'Babbage', Company = 'Difference Co'),
            new Lead(FirstName = 'Ada', LastName = 'Byron', Company = 'Poetry Partners')
        };
    }

    private static GetLeadDetailAction.Request searchFor(String searchTerm) {
        GetLeadDetailAction.Request req = new GetLeadDetailAction.Request();
        req.searchTerm = searchTerm;
        return req;
    }

    @IsTest
    static void execute_searchTermSingleMatch_returnsLead() {
        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ searchFor('lovelace ADA') }
        );
        Test.stopTest();

        GetLeadDetailAction.Response res = responses[0];
        Assert.isTrue(res.isSuccess, 'Unique name match should succeed regardless of word order and case');
        Assert.areEqual('Lovelace', res.lastName);
        Assert.areEqual([SELECT Id FROM Lead WHERE LastName = 'Lovelace' LIMIT 1].Id, res.leadId);
    }

    @IsTest
    static void execute_searchTermByCompany_returnsLead() {
        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ searchFor('Difference') }
        );
        Test.stopTest();

        Assert.isTrue(responses[0].isSuccess, 'Unique company match should succeed');
        Assert.areEqual('Babbage', responses[0].lastName);
        Assert.isNull(responses[0].annualRevenueLabel, 'No revenue label when AnnualRevenue is blank');
        Assert.isFalse(responses[0].hasAnnualRevenue, 'Flag false when AnnualRevenue is blank');
        Assert.isFalse(responses[0].hasRating, 'Flag false when Rating is blank');
        Assert.areEqual('Babbage', responses[0].fullName, 'Full name without first name');
        Assert.areEqual('B', responses[0].initials);
        Assert.areEqual('Difference Co', responses[0].subtitle, 'Subtitle is just the company without a title');
        Assert.areEqual('Unrated', responses[0].ratingLabel);
    }

    @IsTest
    static void execute_searchTermMultipleMatches_returnsCandidates() {
        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ searchFor('Ada') }
        );
        Test.stopTest();

        GetLeadDetailAction.Response res = responses[0];
        Assert.isFalse(res.isSuccess, 'Ambiguous search should not pick a Lead');
        Assert.areEqual('MULTIPLE_MATCHES', res.errorType);
        Assert.areEqual(2, res.matchingLeads.size(), 'Both Ada Leads listed as candidates');
        Assert.isNull(res.lastName, 'No Lead details returned when ambiguous');
    }

    @IsTest
    static void execute_searchTermNoMatch_returnsNotFound() {
        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ searchFor('Ada Babbage') }
        );
        Test.stopTest();

        Assert.isFalse(responses[0].isSuccess, 'Every word must match the same Lead');
        Assert.areEqual('NOT_FOUND', responses[0].errorType);
    }

    @IsTest
    static void execute_searchTermWithWildcards_isTreatedLiterally() {
        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ searchFor('%') }
        );
        Test.stopTest();

        Assert.areEqual('NOT_FOUND', responses[0].errorType, 'A bare % must not match every Lead');
    }

    @IsTest
    static void execute_emptyRequestList_returnsEmptyList() {
        Assert.areEqual(0, GetLeadDetailAction.execute(new List<GetLeadDetailAction.Request>()).size());
        Assert.areEqual(0, GetLeadDetailAction.execute(null).size());
    }

    private static GetLeadDetailAction.Request requestFor(Id leadId) {
        GetLeadDetailAction.Request req = new GetLeadDetailAction.Request();
        req.leadId = leadId;
        return req;
    }

    @IsTest
    static void execute_validLeadId_returnsAllFields() {
        Lead lead = [SELECT Id FROM Lead WHERE LastName = 'Lovelace' LIMIT 1];

        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ requestFor(lead.Id) }
        );
        Test.stopTest();

        Assert.areEqual(1, responses.size(), 'One response per request');
        GetLeadDetailAction.Response res = responses[0];
        Assert.isTrue(res.isSuccess, 'Lookup should succeed');
        Assert.isNull(res.errorMessage, 'No error expected');
        Assert.areEqual('Ada', res.firstName);
        Assert.areEqual('Lovelace', res.lastName);
        Assert.areEqual('Analytical Engines Ltd', res.company);
        Assert.areEqual('CTO', res.title);
        Assert.areEqual('ada@example.com', res.email);
        Assert.areEqual('555-0100', res.phone);
        Assert.areEqual('Open - Not Contacted', res.status);
        Assert.areEqual('Hot', res.rating);
        Assert.areEqual('Web', res.leadSource);
        Assert.areEqual('Technology', res.industry);
        Assert.areEqual(1500000, res.annualRevenue);
        Assert.isTrue(res.annualRevenueLabel.startsWith('$'), 'Revenue label is formatted for display');
        Assert.areEqual('Ada Lovelace', res.fullName);
        Assert.areEqual('AL', res.initials);
        Assert.areEqual('CTO · Analytical Engines Ltd', res.subtitle);
        Assert.areEqual('Hot', res.ratingLabel);
        Assert.isTrue(res.salesforceUrl.endsWith('/lightning/r/Lead/' + lead.Id + '/view'), 'Record URL points at the Lead');
        Assert.areEqual('error', res.ratingVariant, 'Hot rating maps to error badge');
        Assert.areEqual('secondary', res.statusVariant, 'Open status maps to secondary badge');
        Assert.isTrue(res.hasEmail && res.hasRating && res.hasAnnualRevenue && res.hasTitle, 'Display flags set for populated fields');
        Assert.areEqual(Date.today().year(), Integer.valueOf(res.createdDate.left(4)), 'createdDate formatted as yyyy-MM-dd');
    }

    @IsTest
    static void execute_nullLeadId_returnsMissingInput() {
        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ requestFor(null) }
        );
        Test.stopTest();

        Assert.isFalse(responses[0].isSuccess, 'Null leadId should fail');
        Assert.areEqual('MISSING_INPUT', responses[0].errorType);
    }

    @IsTest
    static void execute_deletedLead_returnsNotFound() {
        Lead lead = [SELECT Id FROM Lead WHERE LastName = 'Babbage' LIMIT 1];
        Id deletedId = lead.Id;
        delete lead;

        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ requestFor(deletedId) }
        );
        Test.stopTest();

        Assert.isFalse(responses[0].isSuccess, 'Deleted Lead should not be found');
        Assert.areEqual('NOT_FOUND', responses[0].errorType);
    }

    @IsTest
    static void execute_multipleRequests_preservesOrder() {
        Lead ada = [SELECT Id FROM Lead WHERE LastName = 'Lovelace' LIMIT 1];
        Lead charles = [SELECT Id FROM Lead WHERE LastName = 'Babbage' LIMIT 1];

        Test.startTest();
        List<GetLeadDetailAction.Response> responses = GetLeadDetailAction.execute(
            new List<GetLeadDetailAction.Request>{ requestFor(charles.Id), requestFor(null), requestFor(ada.Id) }
        );
        Test.stopTest();

        Assert.areEqual(3, responses.size(), 'One response per request');
        Assert.areEqual('Babbage', responses[0].lastName);
        Assert.isFalse(responses[1].isSuccess);
        Assert.areEqual('Lovelace', responses[2].lastName);
    }
}

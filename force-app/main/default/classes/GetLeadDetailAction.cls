/**
 * Retrieves Lead record fields for display in the leadDetailCard widget.
 * Callable from Agentforce Actions, Flows, and the SFLeadInquiry MCP server.
 * Accepts either a Lead Id or a free-text search term (person name and/or company).
 * A search term resolves to a Lead only when exactly one Lead matches every word;
 * otherwise the response lists the candidates so the caller can ask the user to pick one.
 */
public without sharing class GetLeadDetailAction {

    private static final Integer MAX_SEARCH_RESULTS = 200;
    private static final Integer MAX_CANDIDATES = 5;

    private static final String ERROR_MISSING_INPUT = 'MISSING_INPUT';
    private static final String ERROR_NOT_FOUND = 'NOT_FOUND';
    private static final String ERROR_MULTIPLE_MATCHES = 'MULTIPLE_MATCHES';

    // ─── Invocable Method ────────────────────────────────────────────────────

    /**
     * Resolves each request to a Lead (by Id, or by search term) and maps it to a
     * Response carrying the fields expected by the leadDetailCard widget schema.json contract.
     * @param requests List of Request inputs; each carries a Lead Id or a search term
     * @return List of Response outputs; one per request, in the same order
     */
    @InvocableMethod(
        label='Get Lead Detail'
        description='Shows a Lead detail card. Find the Lead by Lead Id, or by the person name and/or company name (e.g. "Kristen Akin" or "Aethna").'
        category='Lead'
    )
    public static List<Response> execute(List<Request> requests) {
        List<Response> responses = new List<Response>();
        if (requests == null || requests.isEmpty()) {
            return responses;
        }

        Set<Id> leadIds = new Set<Id>();
        Set<String> searchTokens = new Set<String>();
        for (Request req : requests) {
            if (req.leadId != null) {
                leadIds.add(req.leadId);
            } else if (String.isNotBlank(req.searchTerm)) {
                searchTokens.addAll(tokenize(req.searchTerm));
            }
        }

        Map<Id, Lead> leadsById;
        List<Lead> searchCandidates;
        try {
            leadsById = queryLeadsById(leadIds);
            searchCandidates = searchLeads(searchTokens);
        } catch (QueryException e) {
            for (Request req : requests) {
                responses.add(failure(e.getMessage(), e.getTypeName()));
            }
            return responses;
        }

        for (Request req : requests) {
            responses.add(buildResponse(req, leadsById, searchCandidates));
        }
        return responses;
    }

    // ─── Queries ─────────────────────────────────────────────────────────────

    private static Map<Id, Lead> queryLeadsById(Set<Id> leadIds) {
        if (leadIds.isEmpty()) {
            return new Map<Id, Lead>();
        }
        return new Map<Id, Lead>([
            SELECT Id, FirstName, LastName, Company, Title,
                   Email, Phone, Status, Rating, LeadSource,
                   Industry, AnnualRevenue, CreatedDate
            FROM Lead
            WHERE Id IN :leadIds
            WITH USER_MODE
        ]);
    }

    /**
     * Returns Leads whose first name, last name, or company contains any search token.
     * Per-request filtering (every token must match) happens in Apex afterwards.
     */
    private static List<Lead> searchLeads(Set<String> searchTokens) {
        if (searchTokens.isEmpty()) {
            return new List<Lead>();
        }
        List<String> patterns = new List<String>();
        for (String token : searchTokens) {
            patterns.add('%' + escapeLikeWildcards(token) + '%');
        }
        return [
            SELECT Id, FirstName, LastName, Company, Title,
                   Email, Phone, Status, Rating, LeadSource,
                   Industry, AnnualRevenue, CreatedDate
            FROM Lead
            WHERE FirstName LIKE :patterns
               OR LastName LIKE :patterns
               OR Company LIKE :patterns
            WITH USER_MODE
            ORDER BY LastModifiedDate DESC
            LIMIT :MAX_SEARCH_RESULTS
        ];
    }

    // ─── Response Building ───────────────────────────────────────────────────

    private static Response buildResponse(Request req, Map<Id, Lead> leadsById, List<Lead> searchCandidates) {
        if (req.leadId != null) {
            Lead lead = leadsById.get(req.leadId);
            return lead == null
                ? failure('Lead not found: ' + req.leadId, ERROR_NOT_FOUND)
                : success(lead);
        }

        if (String.isBlank(req.searchTerm)) {
            return failure('Provide a Lead Id or a search term (person name or company).', ERROR_MISSING_INPUT);
        }

        List<Lead> matches = filterMatches(searchCandidates, tokenize(req.searchTerm));
        if (matches.isEmpty()) {
            return failure('No Lead matches "' + req.searchTerm + '".', ERROR_NOT_FOUND);
        }
        if (matches.size() == 1) {
            return success(matches[0]);
        }

        Response res = failure(
            matches.size() + ' Leads match "' + req.searchTerm + '". Ask the user which one they mean, then call again with its leadId.',
            ERROR_MULTIPLE_MATCHES
        );
        res.matchingLeads = new List<String>();
        for (Integer i = 0; i < Math.min(matches.size(), MAX_CANDIDATES); i++) {
            res.matchingLeads.add(describeCandidate(matches[i]));
        }
        return res;
    }

    private static List<Lead> filterMatches(List<Lead> candidates, List<String> tokens) {
        List<Lead> matches = new List<Lead>();
        for (Lead candidate : candidates) {
            String searchableText = (
                (candidate.FirstName ?? '') + ' ' + (candidate.LastName ?? '') + ' ' + (candidate.Company ?? '')
            ).toLowerCase();
            Boolean matchesAll = true;
            for (String token : tokens) {
                if (!searchableText.contains(token)) {
                    matchesAll = false;
                    break;
                }
            }
            if (matchesAll) {
                matches.add(candidate);
            }
        }
        return matches;
    }

    private static Response success(Lead lead) {
        Response res = new Response();
        res.isSuccess     = true;
        res.leadId        = lead.Id;
        res.firstName     = lead.FirstName;
        res.lastName      = lead.LastName;
        res.company       = lead.Company;
        res.title         = lead.Title;
        res.email         = lead.Email;
        res.phone         = lead.Phone;
        res.status        = lead.Status;
        res.rating        = lead.Rating;
        res.leadSource    = lead.LeadSource;
        res.industry      = lead.Industry;
        res.annualRevenue = lead.AnnualRevenue;
        res.annualRevenueLabel = lead.AnnualRevenue == null ? null : '$' + lead.AnnualRevenue.format();
        res.createdDate   = lead.CreatedDate?.format('yyyy-MM-dd');
        res.fullName      = String.isBlank(lead.FirstName) ? lead.LastName : lead.FirstName + ' ' + lead.LastName;
        res.initials      = buildInitials(lead.FirstName, lead.LastName);
        res.salesforceUrl = URL.getOrgDomainUrl().toExternalForm() + '/lightning/r/Lead/' + lead.Id + '/view';
        res.statusVariant = statusVariant(lead.Status);
        res.ratingVariant = ratingVariant(lead.Rating);
        res.ratingLabel   = String.isBlank(lead.Rating) ? 'Unrated' : lead.Rating;
        res.subtitle      = String.isBlank(lead.Title) ? lead.Company : lead.Title + ' · ' + lead.Company;
        setDisplayFlags(res);
        return res;
    }

    /**
     * Sets the has* flags for callers that need to know which fields are populated.
     * The leadDetailCard widget does not use them: nested meta.if expressions such as
     * {!$attrs.hasRating = true} fail to evaluate in the MCP widget renderer, so the widget
     * relies on pre-built display fields (subtitle, ratingLabel) instead.
     */
    private static void setDisplayFlags(Response res) {
        res.hasTitle = String.isNotBlank(res.title);
        res.hasEmail = String.isNotBlank(res.email);
        res.hasPhone = String.isNotBlank(res.phone);
        res.hasStatus = String.isNotBlank(res.status);
        res.hasRating = String.isNotBlank(res.rating);
        res.hasLeadSource = String.isNotBlank(res.leadSource);
        res.hasIndustry = String.isNotBlank(res.industry);
        res.hasAnnualRevenue = String.isNotBlank(res.annualRevenueLabel);
        res.hasCreatedDate = String.isNotBlank(res.createdDate);
    }

    private static Response failure(String message, String errorType) {
        Response res = new Response();
        res.isSuccess    = false;
        res.errorMessage = message;
        res.errorType    = errorType;
        return res;
    }

    // ─── Helpers ─────────────────────────────────────────────────────────────

    /**
     * Badge variants are computed here instead of with IF() in the widget,
     * mirroring the reference tile pattern (variant bound straight to a field).
     */
    private static String statusVariant(String status) {
        if (String.isBlank(status)) {
            return 'secondary';
        }
        if (status.containsIgnoreCase('Not Converted')) {
            return 'error';
        }
        if (status.containsIgnoreCase('Converted')) {
            return 'success';
        }
        if (status.containsIgnoreCase('Working')) {
            return 'warning';
        }
        return 'secondary';
    }

    private static String ratingVariant(String rating) {
        switch on rating {
            when 'Hot' {
                return 'error';
            }
            when 'Warm' {
                return 'warning';
            }
            when else {
                return 'secondary';
            }
        }
    }

    private static String buildInitials(String firstName, String lastName) {
        String initials = (String.isBlank(firstName) ? '' : firstName.left(1))
            + (String.isBlank(lastName) ? '' : lastName.left(1));
        return initials.toUpperCase();
    }

    private static List<String> tokenize(String searchTerm) {
        List<String> tokens = new List<String>();
        for (String part : searchTerm.trim().toLowerCase().split('\\s+')) {
            if (String.isNotBlank(part)) {
                tokens.add(part);
            }
        }
        return tokens;
    }

    private static String escapeLikeWildcards(String token) {
        return token.replace('\\', '\\\\').replace('%', '\\%').replace('_', '\\_');
    }

    private static String describeCandidate(Lead lead) {
        String fullName = String.isBlank(lead.FirstName) ? lead.LastName : lead.FirstName + ' ' + lead.LastName;
        return fullName + ' — ' + lead.Company + ' (leadId: ' + lead.Id + ')';
    }

    // ─── Request / Response DTOs ─────────────────────────────────────────────

    /**
     * Input parameters supplied by the calling Action, Flow, or MCP client.
     * Provide leadId when known; otherwise provide searchTerm.
     */
    public class Request {
        @InvocableVariable(label='Lead Id' description='Id of the Lead record (starts with 00Q). Use when known; otherwise use searchTerm.')
        public Id leadId;

        @InvocableVariable(label='Search Term' description='Person name and/or company of the Lead, e.g. "Kristen Akin" or "Akin Aethna". Word order does not matter. Used when leadId is not provided.')
        public String searchTerm;
    }

    /**
     * Output returned to the calling Action, Flow, or MCP client.
     * Field names match the leadDetailCard widget schema.json attribute contract exactly.
     */
    public class Response {
        @InvocableVariable(label='Success' description='Whether exactly one Lead was found and returned')
        public Boolean isSuccess;

        @InvocableVariable(label='Error Message' description='Error details if the action failed')
        public String errorMessage;

        @InvocableVariable(label='Error Type' description='MISSING_INPUT, NOT_FOUND, MULTIPLE_MATCHES, or an exception type name')
        public String errorType;

        @InvocableVariable(label='Matching Leads' description='When errorType is MULTIPLE_MATCHES: up to 5 candidates as "Name — Company (leadId: ...)"')
        public List<String> matchingLeads;

        @InvocableVariable(label='Lead Id' description='Id of the returned Lead')
        public String leadId;

        @InvocableVariable(label='First Name' description='Lead first name')
        public String firstName;

        @InvocableVariable(label='Last Name' description='Lead last name')
        public String lastName;

        @InvocableVariable(label='Company' description='Lead company name')
        public String company;

        @InvocableVariable(label='Title' description='Lead job title')
        public String title;

        @InvocableVariable(label='Email' description='Lead email address')
        public String email;

        @InvocableVariable(label='Phone' description='Lead phone number')
        public String phone;

        @InvocableVariable(label='Status' description='Lead status (e.g. Working - Contacted)')
        public String status;

        @InvocableVariable(label='Rating' description='Lead rating: Hot, Warm, or Cold')
        public String rating;

        @InvocableVariable(label='Lead Source' description='Origin of the lead')
        public String leadSource;

        @InvocableVariable(label='Industry' description='Industry the lead company operates in')
        public String industry;

        @InvocableVariable(label='Annual Revenue' description='Annual revenue of the lead company')
        public Decimal annualRevenue;

        @InvocableVariable(label='Annual Revenue Label' description='Annual revenue formatted for display (e.g. $1,500,000); blank when not set')
        public String annualRevenueLabel;

        @InvocableVariable(label='Created Date' description='Lead record creation date as yyyy-MM-dd string')
        public String createdDate;

        @InvocableVariable(label='Full Name' description='Lead first and last name for display')
        public String fullName;

        @InvocableVariable(label='Initials' description='Lead initials for the avatar (e.g. AL)')
        public String initials;

        @InvocableVariable(label='Salesforce URL' description='Link to open the Lead record in Salesforce')
        public String salesforceUrl;

        @InvocableVariable(label='Status Variant' description='Badge variant for Status: success, warning, error, or secondary')
        public String statusVariant;

        @InvocableVariable(label='Rating Variant' description='Badge variant for Rating: error (Hot), warning (Warm), or secondary')
        public String ratingVariant;

        @InvocableVariable(label='Subtitle' description='Display line: "Title · Company", or just Company when Title is blank')
        public String subtitle;

        @InvocableVariable(label='Rating Label' description='Rating for the badge; "Unrated" when Rating is blank')
        public String ratingLabel;

        @InvocableVariable(label='Has Title' description='Display flag: whether Title has a value')
        public Boolean hasTitle;

        @InvocableVariable(label='Has Email' description='Display flag: whether Email has a value')
        public Boolean hasEmail;

        @InvocableVariable(label='Has Phone' description='Display flag: whether Phone has a value')
        public Boolean hasPhone;

        @InvocableVariable(label='Has Status' description='Display flag: whether Status has a value')
        public Boolean hasStatus;

        @InvocableVariable(label='Has Rating' description='Display flag: whether Rating has a value')
        public Boolean hasRating;

        @InvocableVariable(label='Has Lead Source' description='Display flag: whether Lead Source has a value')
        public Boolean hasLeadSource;

        @InvocableVariable(label='Has Industry' description='Display flag: whether Industry has a value')
        public Boolean hasIndustry;

        @InvocableVariable(label='Has Annual Revenue' description='Display flag: whether Annual Revenue has a value')
        public Boolean hasAnnualRevenue;

        @InvocableVariable(label='Has Created Date' description='Display flag: whether Created Date has a value')
        public Boolean hasCreatedDate;
    }
}

// Loads the eight made-up sample households and prints their packet Ids.
// Run with: sf apex run --file scripts/load-households.apex
// Running it again replaces the sample households and anything saved on them.
Map<String, Id> ids = DocumentSampleLoader.loadMainHouseholds();
for (String ref : DocumentSampleLoader.refs()) {
    System.debug(LoggingLevel.INFO, 'HH-' + ref + ' ' + ids.get(ref));
}

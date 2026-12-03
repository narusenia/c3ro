module greeting;

<* "Hello, <name>!". Temp memory. *>
fn String tgreet(String name) => string::tformat("Hello, %s!", name);

<* The greeting in capitals. Temp memory. *>
fn String tshout(String name) => tgreet(name).to_upper_tcopy();

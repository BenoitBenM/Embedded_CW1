# Current idea 

## Mobile App framework

A good choice could be flutter, although React Native and C# are also an option.

In both cases, I'd have to code the backend for the app, to decide on which framework will be used I'll ask Benoit. 

IOS compatibility will require a macbook (which both Benoit and Max have access to). 

## Remote database 

### Setup

Database will be hosted on a virtual machine that will likely be connected through the cloud.

Choice of database for now is MySQL using python for interfacing (to ensure that everyone can read the code and understand it).

Tables include Temperature records, User's Coffee Observer usage history (timestamps of when they put the coffee cup and when they took the coffee cup away), User's Coffee configuration 
### User configuration


- User's Coffee Mug weight (IF and only if the user has set this, otherwise it will have the default value)
- User's temperature preference (floating point number)
- Any other user specific preferences that can be set. 

### Pi to database communication 

When a new coffee is placed, Pi sends a message to the remote database which tells it that coffee has been placed, this is recorded.

Remote database then expects an update at least once per minute from the pi, but realistically the pi should send updates at least every 5 seconds. All updates are logged in the database. 

No update for more than a minute -> a problem has occured. 

If Coffee cup is collected from the observer, then Pi sends a final message to the database telling it that the coffee "session" has ended, this is also logged in the database (very important) 


### database to app communication

If user is logged in, App sends a request to the database asking for the User's mug state. Output is shown accordingly to user if there is no mug, or if there is a mug and whether it has reached desired temperature.

After initial request, app will send requests every ~5 seconds to stay in sync with database. 

All other interactions are very simple where application sends update to database if user wants to update their configuration, or requests information from the database as it sees fit. 

## Communication protocol

Current plan is to use HTTP due to simplicity and security (although MQTT is still not out of the picture and the change may be made).

## Time prediction

### Theory

The equation for rate of temperature decrease is simply Newton's Law of Cooling:


$dT/dt = -k(T-T_{room})$
$k = \frac{hA}{mc}$

Which then can be used to prove that

$T(t) = T_{S} + (T_{0}-T_{S})e^{-kt}$

- $T$ is temperature
- $T_{room}$ is the room temperature
- $h$ is the heat transfer coefficient
- $A$ is the surface area exposed to air
- $m$ is the mass of the coffee
- $c$ is the specific heat of coffee.

### Application

For a given mug, A h and c are all constants and therefore by running an experiment, the value of ha/c can be calculated as long as m is known (which is what the load cell is for).


if the precise mass of the cup is not known, then another variable (mass of the cup) is introduced which makes this a 2 variable problem, this will require 2 experiments in order to solve for both ha/c and mass of the cup (which is equal to m_{loadcell} - m).

In the case of a new user with uncalibrated data, h A m and c are all estimated based on common values. 
